// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";

/// @title TeamVesting
/// @notice One per team member, all on the same schedule: nothing unlocks during the cliff,
///         then tokens unlock linearly. Built on OpenZeppelin's audited VestingWallet.
///         Team wallets and these contracts are published on the site.
/// @dev The cliff is modelled by starting the linear schedule at `cliffEnd`, so
///      "3-month cliff, then 12 months linear" = start at now + 90 days, duration 365 days.
contract TeamVesting is VestingWallet {
    constructor(address beneficiary, uint64 cliffEnd, uint64 linearDuration)
        VestingWallet(beneficiary, cliffEnd, linearDuration)
    {}
}
