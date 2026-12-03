// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

/// @title Highwater oracle adapter
/// @notice Optional external fallback price source for settlement. v4 has no built-in
///         oracle; HIGHWATER's primary reference is its own jump-clamped TWAP. This
///         adapter is consulted only when that internal TWAP is unavailable, and the
///         hook still checks it against spot before use.
interface IHighwaterOracle {
    /// @notice Reference price in sqrtPriceX96 (Q64.96) for the given pool.
    /// @dev Must revert or return 0 when the reference cannot be trusted.
    function getReferenceSqrtPriceX96(PoolKey calldata key) external view returns (uint160 sqrtPriceX96);
}
