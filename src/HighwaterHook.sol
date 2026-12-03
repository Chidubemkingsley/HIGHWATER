// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "@uniswap/v4-core/src/libraries/FixedPoint128.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";

import {NavLib} from "./libraries/NavLib.sol";
import {HighwaterLib} from "./libraries/HighwaterLib.sol";
import {IHighwaterOracle} from "./interfaces/IHighwaterOracle.sol";

/// @title HIGHWATER
/// @notice Curated Uniswap v4 liquidity vault where the curator earns a performance fee
///         only after beating an unmanaged HODL benchmark — settled ex-post each epoch.
/// @dev UHI11: Active Management & Curation.
///      - Hook owns the single shared position (external modifyLiquidity gated).
///      - Depositors hold ERC-20 vault shares and follow the curator.
///      - Curator rebalances the active tick range.
///      - `settleEpoch` compares strategy NAV vs HODL of epoch-start inventory (oracle-free)
///        and mints fee shares to the curator only on alpha above the high-water mark.
contract HighwaterHook is BaseHook, ERC20, IUnlockCallback, ReentrancyGuardTransient {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using CurrencySettler for Currency;
    using StateLibrary for IPoolManager;
    using SafeERC20 for IERC20;

    // ─────────────────────────────────────────────────────────────────────────
    // Constants / config
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Shared position salt — one hook-owned range for all depositors.
    bytes32 public constant POSITION_SALT = keccak256("HIGHWATER_POSITION_V1");

    /// @dev Dead shares burned on first deposit (inflation guard).
    uint256 public constant DEAD_SHARES = 1_000;

    /// @dev Default epoch length (1 day). Configurable per deployment via constructor.
    uint32 public immutable epochDuration;

    /// @dev Performance fee in bps of positive alpha (e.g. 2000 = 20%).
    uint16 public immutable performanceFeeBps;

    /// @dev Max performance fee (50%).
    uint16 public constant MAX_FEE_BPS = 5_000;

    /// @dev Hard ceiling on spot-vs-reference deviation at settlement (20%).
    uint16 public constant MAX_PRICE_DEVIATION_BPS = 2_000;

    /// @dev v4 has no built-in oracle. We maintain our own per-block, jump-clamped
    ///      observation ring buffer and derive a trailing TWAP from it.
    uint16 private constant ORACLE_SIZE = 128;
    int24 private constant MAX_ORACLE_JUMP_TICKS = 9_116; // Uniswap truncated-oracle cap
    uint32 public constant MIN_ORACLE_WINDOW_SECONDS = 30;
    uint32 public constant MAX_ORACLE_WINDOW_SECONDS = 3_600;

    // ─────────────────────────────────────────────────────────────────────────
    // Errors
    // ─────────────────────────────────────────────────────────────────────────

    error AlreadyInitialized();
    error PoolNotBound();
    error WrongPool();
    error OnlyCurator();
    error OnlyOwner();
    error OnlyCuratorOrKeeper();
    error LiquidityOnlyViaHook();
    error ZeroAmount();
    error ZeroLiquidity();
    error ZeroShares();
    error InvalidTicks();
    error EpochNotElapsed();
    error Slippage();
    error InvalidFee();
    error InvalidCurator();
    error InsufficientShares();
    error InvalidEpochDuration();
    error KeeperTickInRange();
    error UnsupportedCurrency();
    error IdleUnderflow();
    error NothingToSweep();
    error InvalidOracle();
    error PriceUntrusted();
    error InvalidOracleWindow();

    // ─────────────────────────────────────────────────────────────────────────
    // Events
    // ─────────────────────────────────────────────────────────────────────────

    event CuratorUpdated(address indexed oldCurator, address indexed newCurator);
    event KeeperUpdated(address indexed oldKeeper, address indexed newKeeper);
    event OwnerUpdated(address indexed oldOwner, address indexed newOwner);
    event Deposited(address indexed user, uint256 shares, uint256 amount0, uint256 amount1, uint256 navWad);
    event Withdrawn(address indexed user, uint256 shares, uint256 amount0, uint256 amount1, uint256 navWad);
    event Rebalanced(address indexed curator, int24 tickLower, int24 tickUpper, uint128 liquidity);
    event EpochSettled(
        uint256 indexed epochId,
        uint256 strategyNavWad,
        uint256 benchmarkNavWad,
        uint256 alphaWad,
        uint256 feeWad,
        uint256 curatorShares,
        uint256 highWaterMark
    );
    event StrategyMigrated(address indexed oldCurator, address indexed newCurator, int24 tickLower, int24 tickUpper);
    event UnexpectedSwept(address indexed token, address indexed to, uint256 amount);
    event PriceOracleUpdated(address indexed oldOracle, address indexed newOracle);
    event PriceDeviationUpdated(uint16 oldBps, uint16 newBps);
    event OracleWindowUpdated(uint32 oldSeconds, uint32 newSeconds);

    // ─────────────────────────────────────────────────────────────────────────
    // Storage
    // ─────────────────────────────────────────────────────────────────────────

    address public owner;
    address public curator;
    /// @dev Optional keeper address (may be zero = disabled). Can trigger rebalance
    ///      only when the current pool tick has drifted outside the active range.
    address public keeper;

    PoolKey private _poolKey;
    PoolId public boundId;
    bool public bound;

    int24 public tickLower;
    int24 public tickUpper;

    uint8 public decimals0;
    uint8 public decimals1;
    bool public numeraireIsToken1;

    /// @dev Optional settlement oracle. v4 has no built-in oracle; without one, settlement
    ///      is fail-closed (zero fee) because spot price alone is manipulable.
    IHighwaterOracle public priceOracle;
    /// @dev Maximum tolerated spot-vs-reference sqrt-price deviation (bps). Default 5%.
    uint16 public priceDeviationBps = 500;
    /// @dev Trailing TWAP window; finalized observations exclude the current block.
    uint32 public oracleWindowSeconds = 1_800;

    struct Observation {
        uint32 stamp;
        int24 tick;
    }

    /// @dev One observation per timestamp (first swap in a block), clamped per step.
    Observation[ORACLE_SIZE] private _observations;
    uint16 public oracleCount;
    uint16 public oracleHead;

    uint256 public epochId;
    uint256 public epochStartTimestamp;
    uint256 public highWaterMark; // NAV per share WAD

    /// @dev HODL benchmark inventory, snapshotted at the last capital change (raw token units).
    ///      A deposit or withdrawal refreshes it, so incoming capital can never be counted
    ///      as curator alpha at settlement.
    uint256 public benchAmount0;
    uint256 public benchAmount1;

    /// @dev Hook-owned idle inventory tracked internally. Unsolicited ERC-20 transfers or
    ///      ETH sent to the hook are deliberately excluded: they must not move the share
    ///      price or manufacture alpha at settlement.
    uint256 private _idle0;
    uint256 private _idle1;

    // Unlock callback ops
    uint8 private constant OP_DEPOSIT = 1;
    uint8 private constant OP_WITHDRAW = 2;
    uint8 private constant OP_REBALANCE = 3;
    uint8 private constant OP_POKE = 4; // liquidityDelta=0 → realize fees into hook idle

    // ─────────────────────────────────────────────────────────────────────────
    // Modifiers
    // ─────────────────────────────────────────────────────────────────────────

    modifier onlyCurator() {
        if (msg.sender != curator) revert OnlyCurator();
        _;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert OnlyOwner();
        _;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor
    // ─────────────────────────────────────────────────────────────────────────

    /// @param _poolManager Uniswap v4 PoolManager.
    /// @param _owner Admin who can migrate curator / transfer ownership.
    /// @param _curator Initial strategy curator (directs rebalances).
    /// @param _epochDuration Seconds per settlement epoch.
    /// @param _performanceFeeBps Fee on positive alpha, in bps (max 5000).
    /// @param _numeraireIsToken1 If true, NAV is quoted in token1.
    constructor(
        IPoolManager _poolManager,
        address _owner,
        address _curator,
        uint32 _epochDuration,
        uint16 _performanceFeeBps,
        bool _numeraireIsToken1
    ) BaseHook(_poolManager) ERC20("HIGHWATER Vault Share", "HWTR") {
        if (_owner == address(0) || _curator == address(0)) revert InvalidCurator();
        if (_performanceFeeBps > MAX_FEE_BPS) revert InvalidFee();
        if (_epochDuration == 0) revert InvalidEpochDuration();

        owner = _owner;
        curator = _curator;
        epochDuration = _epochDuration;
        performanceFeeBps = _performanceFeeBps;
        numeraireIsToken1 = _numeraireIsToken1;
        highWaterMark = HighwaterLib.WAD; // start at 1.0 NAV/share
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Hook permissions
    // ─────────────────────────────────────────────────────────────────────────

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: true, // bind single pool + seed epoch
            beforeAddLiquidity: true, // gate external LPs
            afterAddLiquidity: false,
            beforeRemoveLiquidity: true, // gate external removes
            afterRemoveLiquidity: false,
            beforeSwap: true, // write manipulation-resistant price observations
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// @dev Record the pre-swap tick once per block. Reading slot0 in beforeSwap means an
    ///      attacker cannot move the recorded price with the swap that follows.
    function _beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        _observeTick();
        return (BaseHook.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function _afterInitialize(address, PoolKey calldata key, uint160, int24) internal override returns (bytes4) {
        if (bound) revert AlreadyInitialized();

        _poolKey = key;
        boundId = key.toId();
        bound = true;

        // Default to full-range until curator rebalances.
        (tickLower, tickUpper,,) = NavLib.fullRangeBounds(key.tickSpacing);

        decimals0 = _currencyDecimals(key.currency0);
        decimals1 = _currencyDecimals(key.currency1);

        epochId = 0;
        epochStartTimestamp = block.timestamp;
        // Bench starts empty until first deposit snapshots inventory.

        return BaseHook.afterInitialize.selector;
    }

    function _beforeAddLiquidity(address sender, PoolKey calldata key, ModifyLiquidityParams calldata, bytes calldata)
        internal
        override
        returns (bytes4)
    {
        _observeTick();
        _requireBoundPool(key);
        // Only the hook itself may modify liquidity (via unlock).
        if (sender != address(this)) revert LiquidityOnlyViaHook();
        return BaseHook.beforeAddLiquidity.selector;
    }

    function _beforeRemoveLiquidity(
        address sender,
        PoolKey calldata key,
        ModifyLiquidityParams calldata,
        bytes calldata
    ) internal override returns (bytes4) {
        _observeTick();
        _requireBoundPool(key);
        if (sender != address(this)) revert LiquidityOnlyViaHook();
        return BaseHook.beforeRemoveLiquidity.selector;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Views
    // ─────────────────────────────────────────────────────────────────────────

    function poolKey() public view returns (PoolKey memory) {
        return _poolKey;
    }

    /// @notice Hook-owned idle inventory that is counted in NAV. Tokens transferred to the
    ///         hook without going through the unlock path are excluded by design.
    function idleBalances() external view returns (uint256 amount0, uint256 amount1) {
        return (_idle0, _idle1);
    }

    /// @notice Inventory valued at an explicit sqrt price. Used by judges/tests to verify
    ///         that settlement composition is not read from manipulable spot.
    function inventoryAtPrice(uint160 sqrtPriceX96) external view returns (uint256 amount0, uint256 amount1) {
        return _inventoryAtPrice(sqrtPriceX96);
    }

    /// @notice Current strategy NAV in numéraire WAD (position + tracked idle balances).
    function strategyNav() public view returns (uint256 navWad) {
        if (!bound) return 0;
        (uint256 amount0, uint256 amount1) = _inventory();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(boundId);
        return NavLib.valueInNumeraire(amount0, amount1, sqrtPriceX96, numeraireIsToken1, decimals0, decimals1);
    }

    /// @notice Unmanaged HODL benchmark NAV: inventory at the last capital change, marked at
    ///         the current pool price. Capital entering or leaving mid-epoch is not alpha.
    function benchmarkNav() public view returns (uint256 navWad) {
        if (!bound) return 0;
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(boundId);
        return
            NavLib.valueInNumeraire(benchAmount0, benchAmount1, sqrtPriceX96, numeraireIsToken1, decimals0, decimals1);
    }

    /// @notice Preview settlement at the same reference price `settleEpoch` would use.
    /// @dev Does not poke; uncollected fee growth is still included in inventory.
    function previewSettle()
        external
        view
        returns (
            uint256 strategyNavWad,
            uint256 benchmarkNavWad,
            uint256 alphaWad,
            uint256 feeWad,
            uint256 curatorShares
        )
    {
        (uint160 markPriceX96, bool trustedPrice) = _settlePrice();
        (uint256 a0, uint256 a1) = _inventoryAtPrice(markPriceX96);
        strategyNavWad = NavLib.valueInNumeraire(a0, a1, markPriceX96, numeraireIsToken1, decimals0, decimals1);
        benchmarkNavWad = NavLib.valueInNumeraire(
            benchAmount0, benchAmount1, markPriceX96, numeraireIsToken1, decimals0, decimals1
        );
        if (!trustedPrice) return (strategyNavWad, benchmarkNavWad, 0, 0, 0);
        (feeWad,, alphaWad) =
            HighwaterLib.settleFee(strategyNavWad, benchmarkNavWad, totalSupply(), highWaterMark, performanceFeeBps);
        curatorShares = HighwaterLib.curatorSharesForFee(feeWad, strategyNavWad, totalSupply());
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Deposit / withdraw
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Deposit tokens and mint vault shares. Assets go into the active curated range.
    function deposit(uint256 amount0Max, uint256 amount1Max, uint256 minShares)
        external
        nonReentrant
        returns (uint256 shares, uint256 amount0, uint256 amount1)
    {
        if (!bound) revert PoolNotBound();
        if (amount0Max == 0 && amount1Max == 0) revert ZeroAmount();

        uint256 navBefore = strategyNav();
        bool firstCapital = (benchAmount0 == 0 && benchAmount1 == 0);

        bytes memory result = poolManager.unlock(
            abi.encode(OP_DEPOSIT, msg.sender, amount0Max, amount1Max, tickLower, tickUpper, uint128(0))
        );
        (amount0, amount1) = abi.decode(result, (uint256, uint256));

        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(boundId);
        uint256 depositNav =
            NavLib.valueInNumeraire(amount0, amount1, sqrtPriceX96, numeraireIsToken1, decimals0, decimals1);
        if (depositNav == 0) revert ZeroLiquidity();

        shares = HighwaterLib.sharesForDeposit(depositNav, totalSupply(), navBefore);
        if (shares < minShares) revert Slippage();
        if (shares == 0) revert ZeroShares();

        // First depositor: burn dead shares to the zero address's sibling (0xdead).
        if (totalSupply() == 0) {
            if (shares <= DEAD_SHARES) revert ZeroShares();
            _mint(address(0xdead), DEAD_SHARES);
            shares -= DEAD_SHARES;
        }

        _mint(msg.sender, shares);

        // HODL benchmark tracks inventory quantities, not a mutable snapshot of NAV.
        // New capital is added to the benchmark so it can never become curator alpha,
        // and a late depositor cannot reset (and erase) alpha already earned this epoch.
        if (firstCapital) _snapshotBenchmark();
        else _adjustBenchmarkOnDeposit(amount0, amount1);

        emit Deposited(msg.sender, shares, amount0, amount1, depositNav);
    }

    /// @notice Burn shares and withdraw a pro-rata slice of the curated position.
    function withdraw(uint256 shares, uint256 minAmount0, uint256 minAmount1)
        external
        nonReentrant
        returns (uint256 amount0, uint256 amount1)
    {
        if (!bound) revert PoolNotBound();
        if (shares == 0) revert ZeroShares();
        if (balanceOf(msg.sender) < shares) revert InsufficientShares();

        uint128 liq = _positionLiquidity();
        uint256 supply = totalSupply();
        uint128 liqToRemove = uint128((uint256(liq) * shares) / supply);

        // Never empty the position while other shares (incl. dead) still claim it —
        // floor division can otherwise zero liquidity and leave live shares with NAV=0.
        if (shares < supply && liqToRemove > 0 && liqToRemove >= liq) {
            liqToRemove = liq - 1;
        }

        _burn(msg.sender, shares);

        // Remove principal to user; ALL accrued fees go to the hook idle first,
        // then the user receives a pro-rata slice of idle (fees shared fairly).
        // Dust shares (liqToRemove rounds to 0) still poke so fee idle is claimable.
        if (liqToRemove > 0) {
            bytes memory result = poolManager.unlock(
                abi.encode(OP_WITHDRAW, msg.sender, uint256(0), uint256(0), tickLower, tickUpper, liqToRemove)
            );
            (amount0, amount1) = abi.decode(result, (uint256, uint256));
        } else if (liq > 0) {
            poolManager.unlock(
                abi.encode(OP_POKE, msg.sender, uint256(0), uint256(0), tickLower, tickUpper, uint128(0))
            );
        }

        amount0 += _payoutIdle(msg.sender, true, shares, supply);
        amount1 += _payoutIdle(msg.sender, false, shares, supply);

        // Remaining shareholders (incl. dead / curator) must retain positive NAV.
        // Floor rounding on tiny positions can otherwise leave shares claiming nothing.
        if (totalSupply() > 0 && strategyNav() == 0) revert ZeroLiquidity();

        if (amount0 < minAmount0 || amount1 < minAmount1) revert Slippage();

        // Remove the withdrawing shares' pro-rata claim from the HODL benchmark.
        // This prevents a dust withdrawal from resetting (and erasing) earned alpha.
        _adjustBenchmarkOnWithdraw(shares, supply);

        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(boundId);
        uint256 navOut =
            NavLib.valueInNumeraire(amount0, amount1, sqrtPriceX96, numeraireIsToken1, decimals0, decimals1);

        emit Withdrawn(msg.sender, shares, amount0, amount1, navOut);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Curation: rebalance / migrate / settle
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Curator moves the active range. Inventory is withdrawn from the old range
    ///         and redeposited into `[newLower, newUpper]`.
    function rebalance(int24 newLower, int24 newUpper) external onlyCurator nonReentrant {
        if (!bound) revert PoolNotBound();
        _validateTicks(newLower, newUpper);

        uint128 liq = _positionLiquidity();
        if (liq > 0) {
            poolManager.unlock(abi.encode(OP_REBALANCE, msg.sender, uint256(0), uint256(0), newLower, newUpper, liq));
        } else {
            tickLower = newLower;
            tickUpper = newUpper;
        }

        emit Rebalanced(msg.sender, tickLower, tickUpper, _positionLiquidity());
    }

    /// @notice Keeper-triggered rebalance. Only callable when the current pool tick has
    ///         drifted outside [tickLower, tickUpper]. The new range is supplied by the
    ///         caller (typically computed off-chain or by HighwaterKeeper) but must pass
    ///         the same tick validation as a curator rebalance.
    /// @dev Separates *who decides the range* (curator, any time) from
    ///      *automatic execution* (keeper, only when price leaves the active range).
    function keeperRebalance(int24 newLower, int24 newUpper) external nonReentrant {
        if (msg.sender != keeper) revert OnlyCuratorOrKeeper();
        if (!bound) revert PoolNotBound();

        (, int24 currentTick,,) = poolManager.getSlot0(boundId);
        if (currentTick >= tickLower && currentTick <= tickUpper) revert KeeperTickInRange();

        _validateTicks(newLower, newUpper);

        // S3 fix: the new range must actually cover the current tick.
        // Without this, a compromised keeper could move the range to a tick-free zone,
        // leaving depositor inventory permanently out of range and earning no fees.
        if (currentTick < newLower || currentTick > newUpper) revert InvalidTicks();

        uint128 liq = _positionLiquidity();
        if (liq > 0) {
            poolManager.unlock(abi.encode(OP_REBALANCE, msg.sender, uint256(0), uint256(0), newLower, newUpper, liq));
        } else {
            tickLower = newLower;
            tickUpper = newUpper;
        }

        emit Rebalanced(msg.sender, tickLower, tickUpper, _positionLiquidity());
    }

    /// @notice Owner migrates curation rights (and optionally the active range) to a new curator.
    function migrateStrategy(address newCurator, int24 newLower, int24 newUpper, bool doRebalance)
        external
        onlyOwner
        nonReentrant
    {
        if (newCurator == address(0)) revert InvalidCurator();
        address old = curator;
        curator = newCurator;
        emit CuratorUpdated(old, newCurator);

        if (doRebalance) {
            _validateTicks(newLower, newUpper);
            uint128 liq = _positionLiquidity();
            if (liq > 0) {
                // Temporarily allow unlock path; curator check is bypassed because owner drives migration.
                poolManager.unlock(
                    abi.encode(OP_REBALANCE, newCurator, uint256(0), uint256(0), newLower, newUpper, liq)
                );
            } else {
                tickLower = newLower;
                tickUpper = newUpper;
            }
            // S2 fix: refresh the HODL benchmark to reflect the post-migration inventory
            // composition. Without this, the next epoch compares strategy NAV against the
            // old range's snapshot, attributing the forced composition shift as alpha.
            _snapshotBenchmark();
        }

        emit StrategyMigrated(old, newCurator, tickLower, tickUpper);
    }

    /// @notice Permissionless epoch settlement.
    /// @dev Compares strategy NAV to HODL of epoch-start inventory. Mints fee shares to curator
    ///      only on positive alpha above the high-water mark. Then opens the next epoch snapshot.
    function settleEpoch() external nonReentrant returns (uint256 feeWad, uint256 curatorShares) {
        if (!bound) revert PoolNotBound();
        if (block.timestamp < epochStartTimestamp + epochDuration) revert EpochNotElapsed();

        // Realize uncollected fees into idle so NAV and the next HODL snapshot agree.
        if (_positionLiquidity() > 0) {
            poolManager.unlock(
                abi.encode(OP_POKE, address(this), uint256(0), uint256(0), tickLower, tickUpper, uint128(0))
            );
        }

        // Settlement price: reference oracle price if configured and agreeing with spot.
        // Fail closed by REVERTING, never by settling and rolling the epoch — otherwise a
        // permissionless caller could permanently confiscate the alpha in a bad-price block.
        (uint160 markPriceX96, bool trustedPrice) = _settlePrice();
        if (!trustedPrice) revert PriceUntrusted();

        // Position composition must also be computed at the reference price. Computing it
        // at spot would let an in-band wick inflate NAV before it is marked at the oracle.
        (uint256 a0, uint256 a1) = _inventoryAtPrice(markPriceX96);
        uint256 strategyNavWad =
            NavLib.valueInNumeraire(a0, a1, markPriceX96, numeraireIsToken1, decimals0, decimals1);
        uint256 benchmarkNavWad = NavLib.valueInNumeraire(
            benchAmount0, benchAmount1, markPriceX96, numeraireIsToken1, decimals0, decimals1
        );
        uint256 supply = totalSupply();

        uint256 alphaWad;
        uint256 newHwm;
        (feeWad, newHwm, alphaWad) =
            HighwaterLib.settleFee(strategyNavWad, benchmarkNavWad, supply, highWaterMark, performanceFeeBps);

        curatorShares = HighwaterLib.curatorSharesForFee(feeWad, strategyNavWad, supply);
        if (curatorShares > 0) {
            _mint(curator, curatorShares);
        }
        highWaterMark = newHwm;

        emit EpochSettled(epochId, strategyNavWad, benchmarkNavWad, alphaWad, feeWad, curatorShares, highWaterMark);

        // Roll epoch + refresh HODL snapshot to current inventory.
        unchecked {
            epochId += 1;
        }
        epochStartTimestamp = block.timestamp;
        _snapshotBenchmarkAtPrice(markPriceX96);
    }

    /// @notice Owner sets the optional external settlement fallback. Pass address(0) to
    ///         disable it. The hook's internal TWAP remains the primary source; the
    ///         external oracle is consulted only when the internal TWAP returns 0.
    function setPriceOracle(address newOracle) external onlyOwner {
        if (newOracle != address(0) && newOracle.code.length == 0) revert InvalidOracle();
        address old = address(priceOracle);
        priceOracle = IHighwaterOracle(newOracle);
        emit PriceOracleUpdated(old, newOracle);
    }

    /// @notice Owner sets the maximum spot-vs-reference deviation tolerated at settlement.
    function setPriceDeviationBps(uint16 newBps) external onlyOwner {
        if (newBps > MAX_PRICE_DEVIATION_BPS) revert InvalidFee();
        uint16 old = priceDeviationBps;
        priceDeviationBps = newBps;
        emit PriceDeviationUpdated(old, newBps);
    }

    function setOracleWindowSeconds(uint32 newSeconds) external onlyOwner {
        if (newSeconds < MIN_ORACLE_WINDOW_SECONDS || newSeconds > MAX_ORACLE_WINDOW_SECONDS) {
            revert InvalidOracleWindow();
        }
        uint32 old = oracleWindowSeconds;
        oracleWindowSeconds = newSeconds;
        emit OracleWindowUpdated(old, newSeconds);
    }

    /// @notice Permissionless zero-delta `modifyLiquidity` poke: realises uncollected fees
    ///         into tracked idle without settling an epoch. Useful for keepers and tests.
    function poke() external nonReentrant {
        if (!bound) revert PoolNotBound();
        if (_positionLiquidity() > 0) {
            poolManager.unlock(
                abi.encode(OP_POKE, address(this), uint256(0), uint256(0), tickLower, tickUpper, uint128(0))
            );
        }
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert OnlyOwner();
        address old = owner;
        owner = newOwner;
        emit OwnerUpdated(old, newOwner);
    }

    function setCurator(address newCurator) external onlyOwner {
        if (newCurator == address(0)) revert InvalidCurator();
        address old = curator;
        curator = newCurator;
        emit CuratorUpdated(old, newCurator);
    }

    /// @notice Owner sets (or clears) the keeper address. Pass address(0) to disable.
    /// @dev The keeper may only call `keeperRebalance`, and only when the tick is out of range.
    function setKeeper(address newKeeper) external onlyOwner {
        address old = keeper;
        keeper = newKeeper;
        emit KeeperUpdated(old, newKeeper);
    }

    /// @notice Recover tokens sent to the hook outside the unlock path. Tracked idle
    ///         inventory can never be swept: it belongs to the shareholders.
    function sweepUnexpected(address token, address to) external onlyOwner {
        if (to == address(0)) revert OnlyOwner();
        uint256 unexpected;
        if (token == address(0)) {
            uint256 idleNative = 0;
            if (_poolKey.currency0.isAddressZero()) idleNative = _idle0;
            else if (_poolKey.currency1.isAddressZero()) idleNative = _idle1;
            unexpected = address(this).balance - idleNative;
            if (unexpected == 0) revert NothingToSweep();
            (bool ok,) = to.call{value: unexpected}("");
            require(ok, "ETH_TRANSFER");
        } else {
            uint256 balance = IERC20(token).balanceOf(address(this));
            if (token == Currency.unwrap(_poolKey.currency0)) {
                unexpected = balance > _idle0 ? balance - _idle0 : 0;
            } else if (token == Currency.unwrap(_poolKey.currency1)) {
                unexpected = balance > _idle1 ? balance - _idle1 : 0;
            } else {
                unexpected = balance;
            }
            if (unexpected == 0) revert NothingToSweep();
            IERC20(token).safeTransfer(to, unexpected);
        }
        emit UnexpectedSwept(token, to, unexpected);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Unlock callback
    // ─────────────────────────────────────────────────────────────────────────

    function unlockCallback(bytes calldata rawData) external override onlyPoolManager returns (bytes memory) {
        (uint8 op, address user, uint256 amount0Max, uint256 amount1Max, int24 tLower, int24 tUpper, uint128 liqArg) =
            abi.decode(rawData, (uint8, address, uint256, uint256, int24, int24, uint128));

        PoolKey memory key = _poolKey;

        if (op == OP_DEPOSIT) {
            (uint256 used0, uint256 used1) = _unlockDeposit(key, user, amount0Max, amount1Max, tLower, tUpper);
            return abi.encode(used0, used1);
        }
        if (op == OP_WITHDRAW) {
            (uint256 out0, uint256 out1) = _unlockWithdraw(key, user, tLower, tUpper, liqArg);
            return abi.encode(out0, out1);
        }
        if (op == OP_REBALANCE) {
            _unlockRebalance(key, tLower, tUpper, liqArg);
            return abi.encode(uint256(0), uint256(0));
        }
        if (op == OP_POKE) {
            _unlockPoke(key, tLower, tUpper);
            return abi.encode(uint256(0), uint256(0));
        }
        revert HookNotImplemented();
    }

    /// @dev v4 returns callerDelta = principalDelta + feesAccrued. We MUST separate them:
    ///      principal ↔ user; fees → hook idle (shared by all shareholders).
    function _unlockDeposit(
        PoolKey memory key,
        address user,
        uint256 amount0Max,
        uint256 amount1Max,
        int24 tLower,
        int24 tUpper
    ) internal returns (uint256 used0, uint256 used1) {
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(boundId);
        uint128 liquidity = NavLib.liquidityForAmounts(sqrtPriceX96, tLower, tUpper, amount0Max, amount1Max);
        if (liquidity == 0) revert ZeroLiquidity();

        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: tLower, tickUpper: tUpper, liquidityDelta: int256(uint256(liquidity)), salt: POSITION_SALT
            }),
            ""
        );

        BalanceDelta principal = callerDelta - feesAccrued;
        used0 = _settlePrincipalFrom(key, true, principal.amount0(), user);
        used1 = _settlePrincipalFrom(key, false, principal.amount1(), user);
        _takeFeesToHook(key, feesAccrued);
    }

    function _unlockWithdraw(PoolKey memory key, address user, int24 tLower, int24 tUpper, uint128 liqToRemove)
        internal
        returns (uint256 out0, uint256 out1)
    {
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: tLower, tickUpper: tUpper, liquidityDelta: -int256(uint256(liqToRemove)), salt: POSITION_SALT
            }),
            ""
        );

        BalanceDelta principal = callerDelta - feesAccrued;
        // Fees stay with the vault (idle); only principal goes to the withdrawer.
        _takeFeesToHook(key, feesAccrued);
        out0 = _takePrincipalTo(key, true, principal.amount0(), user);
        out1 = _takePrincipalTo(key, false, principal.amount1(), user);
    }

    function _unlockPoke(PoolKey memory key, int24 tLower, int24 tUpper) internal {
        uint128 liq = _positionLiquidity();
        if (liq == 0) return;

        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({tickLower: tLower, tickUpper: tUpper, liquidityDelta: 0, salt: POSITION_SALT}),
            ""
        );

        // poke: principal should be ~0; take everything owed to the hook as idle.
        BalanceDelta principal = callerDelta - feesAccrued;
        _takeFeesToHook(key, feesAccrued);
        _takePrincipalTo(key, true, principal.amount0(), address(this));
        _takePrincipalTo(key, false, principal.amount1(), address(this));
    }

    function _unlockRebalance(PoolKey memory key, int24 newLower, int24 newUpper, uint128 oldLiq) internal {
        // Split exit/enter to avoid stack-too-deep under solc without via-IR.
        _exitRangeToHook(key, oldLiq);
        _enterRangeFromHook(key, newLower, newUpper);
        tickLower = newLower;
        tickUpper = newUpper;
    }

    function _exitRangeToHook(PoolKey memory key, uint128 oldLiq) internal {
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: tickLower,
                tickUpper: tickUpper,
                liquidityDelta: -int256(uint256(oldLiq)),
                salt: POSITION_SALT
            }),
            ""
        );

        BalanceDelta principal = callerDelta - feesAccrued;
        _takeFeesToHook(key, feesAccrued);
        _takePrincipalTo(key, true, principal.amount0(), address(this));
        _takePrincipalTo(key, false, principal.amount1(), address(this));
    }

    function _enterRangeFromHook(PoolKey memory key, int24 newLower, int24 newUpper) internal {
        // Use tracked idle, not raw balances: unsolicited transfers are not vault assets.
        uint256 got0 = _idle0;
        uint256 got1 = _idle1;

        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(boundId);
        uint128 newLiq = NavLib.liquidityForAmounts(sqrtPriceX96, newLower, newUpper, got0, got1);
        if (newLiq == 0) revert ZeroLiquidity();

        (BalanceDelta addCaller, BalanceDelta addFees) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: newLower, tickUpper: newUpper, liquidityDelta: int256(uint256(newLiq)), salt: POSITION_SALT
            }),
            ""
        );

        BalanceDelta addPrincipal = addCaller - addFees;
        _settlePrincipalFrom(key, true, addPrincipal.amount0(), address(this));
        _settlePrincipalFrom(key, false, addPrincipal.amount1(), address(this));
        _takeFeesToHook(key, addFees);
    }

    function _currencyOf(PoolKey memory key, bool isToken0) private pure returns (Currency) {
        return isToken0 ? key.currency0 : key.currency1;
    }

    function _creditIdle(bool isToken0, uint256 amount) private {
        if (amount == 0) return;
        if (isToken0) _idle0 += amount;
        else _idle1 += amount;
    }

    function _debitIdle(bool isToken0, uint256 amount) private {
        if (amount == 0) return;
        if (isToken0) {
            if (amount > _idle0) revert IdleUnderflow();
            _idle0 -= amount;
        } else {
            if (amount > _idle1) revert IdleUnderflow();
            _idle1 -= amount;
        }
    }

    function _takeFeesToHook(PoolKey memory key, BalanceDelta feesAccrued) internal {
        // Fees are credits (non-negative). Cast via int256 like OZ BaseCustomAccounting.
        if (feesAccrued.amount0() > 0) {
            uint256 amount = uint256(int256(feesAccrued.amount0()));
            _creditIdle(true, amount);
            key.currency0.take(poolManager, address(this), amount, false);
        }
        if (feesAccrued.amount1() > 0) {
            uint256 amount = uint256(int256(feesAccrued.amount1()));
            _creditIdle(false, amount);
            key.currency1.take(poolManager, address(this), amount, false);
        }
    }

    function _settlePrincipalFrom(PoolKey memory key, bool isToken0, int128 deltaAmount, address payer)
        internal
        returns (uint256 paid)
    {
        if (deltaAmount >= 0) return 0;
        paid = SignedMath.abs(int256(deltaAmount));
        if (payer == address(this)) _debitIdle(isToken0, paid);
        _currencyOf(key, isToken0).settle(poolManager, payer, paid, false);
    }

    function _takePrincipalTo(PoolKey memory key, bool isToken0, int128 deltaAmount, address recipient)
        internal
        returns (uint256 received)
    {
        if (deltaAmount <= 0) return 0;
        received = uint256(uint128(deltaAmount));
        if (recipient == address(this)) _creditIdle(isToken0, received);
        _currencyOf(key, isToken0).take(poolManager, recipient, received, false);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internals
    // ─────────────────────────────────────────────────────────────────────────

    function _requireBoundPool(PoolKey calldata key) internal view {
        if (!bound) revert PoolNotBound();
        if (PoolId.unwrap(key.toId()) != PoolId.unwrap(boundId)) revert WrongPool();
    }

    function _validateTicks(int24 lower, int24 upper) internal view {
        int24 spacing = _poolKey.tickSpacing;
        if (lower >= upper) revert InvalidTicks();
        if (lower % spacing != 0 || upper % spacing != 0) revert InvalidTicks();
        if (lower < TickMath.minUsableTick(spacing) || upper > TickMath.maxUsableTick(spacing)) {
            revert InvalidTicks();
        }
    }

    function _positionLiquidity() internal view returns (uint128 liq) {
        (liq,,) = poolManager.getPositionInfo(boundId, address(this), tickLower, tickUpper, POSITION_SALT);
    }

    /// @dev Principal amounts in-range + uncollected fees (fee-growth) + tracked idle balances.
    ///      Uncollected fees MUST count toward strategy NAV or curators are under-paid vs HODL.
    ///      Raw token balances are deliberately not used: unsolicited transfers would
    ///      inflate share price and create false alpha.
    function _inventory() internal view returns (uint256 amount0, uint256 amount1) {
        (uint160 spotX96,,,) = poolManager.getSlot0(boundId);
        return _inventoryAtPrice(spotX96);
    }

    /// @dev Position composition is a function of the supplied sqrt price. Settlement must
    ///      pass the trusted reference price here, not read spot, to avoid in-band wicks.
    function _inventoryAtPrice(uint160 sqrtPriceX96) internal view returns (uint256 amount0, uint256 amount1) {
        (uint128 liq, uint256 feeGrowthInside0LastX128, uint256 feeGrowthInside1LastX128) =
            poolManager.getPositionInfo(boundId, address(this), tickLower, tickUpper, POSITION_SALT);

        if (liq > 0) {
            (amount0, amount1) = NavLib.getPositionTokenAmounts(
                sqrtPriceX96, TickMath.getSqrtPriceAtTick(tickLower), TickMath.getSqrtPriceAtTick(tickUpper), liq
            );

            (uint256 feeGrowthInside0X128, uint256 feeGrowthInside1X128) =
                poolManager.getFeeGrowthInside(boundId, tickLower, tickUpper);

            // Unchecked: fee-growth deltas are designed to wrap (v3/v4 convention).
            unchecked {
                amount0 += FullMath.mulDiv(liq, feeGrowthInside0X128 - feeGrowthInside0LastX128, FixedPoint128.Q128);
                amount1 += FullMath.mulDiv(liq, feeGrowthInside1X128 - feeGrowthInside1LastX128, FixedPoint128.Q128);
            }
        }

        amount0 += _idle0;
        amount1 += _idle1;
    }

    /// @dev Returns the reference price and whether it is safe to settle against.
    ///      Fail-closed: missing, zero, reverting, or diverging references are untrusted.
    function _settlePrice() internal view returns (uint160 markPriceX96, bool trusted) {
        (uint160 spotX96,,,) = poolManager.getSlot0(boundId);

        // Primary: our own jump-clamped, time-weighted v4 observation oracle.
        uint160 referenceX96 = _oracleSqrtPriceX96();

        // Optional external fallback, used only when the internal TWAP is unavailable.
        if (referenceX96 == 0 && address(priceOracle) != address(0)) {
            try priceOracle.getReferenceSqrtPriceX96(_poolKey) returns (uint160 externalRef) {
                referenceX96 = externalRef;
            } catch {
                return (spotX96, false);
            }
        }
        if (referenceX96 == 0) return (spotX96, false);

        // Deviation on PRICE, not sqrt price (Farmenta's documented metric):
        // P = sqrtP^2 / 2^192, so compare spot^2/reference with reference.
        uint256 impliedSpot = FullMath.mulDiv(uint256(spotX96), uint256(spotX96), uint256(referenceX96));
        uint256 diff = impliedSpot > uint256(referenceX96)
            ? impliedSpot - uint256(referenceX96)
            : uint256(referenceX96) - impliedSpot;
        if (diff * 10_000 > uint256(referenceX96) * priceDeviationBps) return (spotX96, false);
        return (referenceX96, true);
    }

    function _observeTick() internal {
        if (!bound) return;
        (, int24 tick,,) = poolManager.getSlot0(boundId);

        if (oracleCount == 0) {
            _observations[0] = Observation({stamp: uint32(block.timestamp), tick: tick});
            oracleHead = 0;
            oracleCount = 1;
            return;
        }

        uint16 idx = oracleHead;
        if (_observations[idx].stamp == uint32(block.timestamp)) return; // one per block

        int24 recorded = tick;
        int24 delta = tick - _observations[idx].tick;
        // Clamp manipulation spikes, matching Uniswap's truncated-oracle pattern.
        if (delta > MAX_ORACLE_JUMP_TICKS) recorded = _observations[idx].tick + MAX_ORACLE_JUMP_TICKS;
        else if (delta < -MAX_ORACLE_JUMP_TICKS) recorded = _observations[idx].tick - MAX_ORACLE_JUMP_TICKS;

        idx = uint16((uint256(idx) + 1) % ORACLE_SIZE);
        _observations[idx] = Observation({stamp: uint32(block.timestamp), tick: recorded});
        oracleHead = idx;
        if (oracleCount < ORACLE_SIZE) oracleCount++;
    }

    /// @notice Trailing time-weighted tick from finalized observations, or 0 if unavailable.
    function _oracleSqrtPriceX96() internal view returns (uint160) {
        if (oracleCount < 2) return 0;
        uint256 end = block.timestamp > 1 ? block.timestamp - 1 : 0; // exclude current block
        // On a young chain, use all history up to `end` rather than failing forever.
        uint256 start = end > oracleWindowSeconds ? end - oracleWindowSeconds : 0;

        uint256 first = oracleCount < ORACLE_SIZE ? 0 : (uint256(oracleHead) + 1) % ORACLE_SIZE;
        int256 weighted;
        uint256 weight;
        uint256 prevStamp;
        int24 prevTick;
        bool havePrev;

        for (uint256 i = 0; i < oracleCount; i++) {
            Observation memory o = _observations[(first + i) % ORACLE_SIZE];
            if (o.stamp < start || o.stamp > end) continue;
            if (!havePrev) {
                prevStamp = o.stamp;
                prevTick = o.tick;
                havePrev = true;
                continue;
            }
            uint256 dt = o.stamp - prevStamp;
            weighted += int256(prevTick) * int256(dt);
            weight += dt;
            prevStamp = o.stamp;
            prevTick = o.tick;
        }
        if (weight == 0) return 0;
        int24 meanTick = int24(weighted / int256(weight));
        return TickMath.getSqrtPriceAtTick(meanTick);
    }

    /// @notice Current manipulation-resistant reference price (0 if unavailable).
    function referenceSqrtPriceX96() external view returns (uint160) {
        return _oracleSqrtPriceX96();
    }

    function observationAt(uint256 index) external view returns (uint32 stamp, int24 tick) {
        Observation memory o = _observations[index];
        return (o.stamp, o.tick);
    }

    function _snapshotBenchmark() internal {
        (uint160 spotX96,,,) = poolManager.getSlot0(boundId);
        _snapshotBenchmarkAtPrice(spotX96);
    }

    function _snapshotBenchmarkAtPrice(uint160 sqrtPriceX96) internal {
        (uint256 a0, uint256 a1) = _inventoryAtPrice(sqrtPriceX96);
        benchAmount0 = a0;
        benchAmount1 = a1;
    }

    /// @dev Add deposited principal to the HODL inventory, preserving earned alpha.
    function _adjustBenchmarkOnDeposit(uint256 amount0, uint256 amount1) internal {
        benchAmount0 += amount0;
        benchAmount1 += amount1;
    }

    /// @dev Remove the withdrawing shares' pro-rata HODL claim, preserving earned alpha.
    function _adjustBenchmarkOnWithdraw(uint256 shares, uint256 supply) internal {
        if (supply == 0) return;
        uint256 remove0 = (benchAmount0 * shares) / supply;
        uint256 remove1 = (benchAmount1 * shares) / supply;
        benchAmount0 -= remove0 > benchAmount0 ? benchAmount0 : remove0;
        benchAmount1 -= remove1 > benchAmount1 ? benchAmount1 : remove1;
    }

    function _payoutIdle(address user, bool isToken0, uint256 shares, uint256 supply)
        internal
        returns (uint256 paid)
    {
        uint256 bal = isToken0 ? _idle0 : _idle1;
        if (bal == 0 || supply == 0) return 0;
        // shares already burned — use supply = pre-burn supply passed in.
        paid = (bal * shares) / supply;
        // Keep ≥1 wei for remaining shareholders when any balance remains.
        if (shares < supply && paid > 0 && paid == bal) paid = bal - 1;
        if (paid == 0) return 0;
        _debitIdle(isToken0, paid);
        Currency currency = _currencyOf(_poolKey, isToken0);
        if (currency.isAddressZero()) {
            (bool ok,) = user.call{value: paid}("");
            require(ok, "ETH_TRANSFER");
        } else {
            IERC20(Currency.unwrap(currency)).safeTransfer(user, paid);
        }
    }

    function _currencyDecimals(Currency currency) internal view returns (uint8) {
        if (currency.isAddressZero()) return 18;
        (bool ok, bytes memory data) = Currency.unwrap(currency).staticcall(abi.encodeWithSignature("decimals()"));
        // Never guess 18: a token with fewer decimals would silently mis-scale NAV
        // and misprice shares. Fail closed instead.
        if (!ok || data.length < 32) revert UnsupportedCurrency();
        return abi.decode(data, (uint8));
    }

    receive() external payable {}
}
