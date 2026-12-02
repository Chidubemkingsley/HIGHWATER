// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.26;

/// @notice Test-only mock of the V3TruncatedOracleAdapter's observe() method.
///
/// The real V3TruncatedOracleAdapter (lib/uniswap-hooks/src/oracles/panoptic/adapters/)
/// is deployed automatically when a pool using OracleHookWithV3Adapters is initialized
/// on-chain. In Foundry tests there is no such pool, so we mock the boundary here.
///
/// The mock stores two tick cumulative values and returns them directly.
/// This lets HighwaterV4TwapOracleTest verify the TWAP arithmetic without needing a
/// fully deployed oracle hook + pool pair.
contract MockV3TruncatedAdapter {
    int56 public tickCumOld; // at (now - twapWindow)
    int56 public tickCumNow; // at now

    bool public shouldRevert;

    /// @notice Set the two cumulative tick values the mock returns.
    /// @param _old   tickCumulative at secondsAgo = twapWindow
    /// @param _now   tickCumulative at secondsAgo = 0
    function setObservations(int56 _old, int56 _now) external {
        tickCumOld = _old;
        tickCumNow = _now;
    }

    /// @notice Make the mock revert on the next observe call (simulates unavailable oracle).
    function setRevert(bool _revert) external {
        shouldRevert = _revert;
    }

    /// @notice Mimics V3TruncatedOracleAdapter.observe(secondsAgos).
    /// secondsAgos is expected to be [twapWindow, 0].
    function observe(uint32[] calldata)
        external
        view
        returns (int56[] memory tickCumulativesTruncated, uint160[] memory secondsPerLiquidityCumulativeX128s)
    {
        if (shouldRevert) revert("MockV3TruncatedAdapter: forced revert");
        tickCumulativesTruncated = new int56[](2);
        tickCumulativesTruncated[0] = tickCumOld;
        tickCumulativesTruncated[1] = tickCumNow;
        secondsPerLiquidityCumulativeX128s = new uint160[](2);
    }
}
