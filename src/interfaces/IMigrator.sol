// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Moves a graduated token's reserve (ETH sent as msg.value, tokens already
///         transferred to the migrator) into DEX liquidity.
/// @dev Kept behind an interface because the DEX we graduate to on Robinhood Chain
///      is not decided yet. The launchpad owner (the team multisig) sets it.
interface IMigrator {
    /// @return pool The pool or pair the liquidity went into.
    function migrate(address token, uint256 tokenAmount) external payable returns (address pool);
}
