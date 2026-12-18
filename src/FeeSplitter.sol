// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title FeeSplitter
/// @notice Receives protocol fees and splits them: 50% PAYF buy-and-burn, 30% Forward Fund,
///         20% operations (by default). Anyone can trigger a split. The team multisig can
///         change the shares or destinations, and every change is an on-chain event.
contract FeeSplitter is Ownable2Step, ReentrancyGuard {
    uint256 public constant BPS = 10_000;

    address public buyback;
    address public forwardFund;
    address public operations;

    uint16 public buybackBps = 5_000;
    uint16 public forwardBps = 3_000;
    uint16 public operationsBps = 2_000;

    uint256 public totalToBuyback;
    uint256 public totalToForwardFund;
    uint256 public totalToOperations;

    event Split(uint256 toBuyback, uint256 toForwardFund, uint256 toOperations);
    event SharesSet(uint16 buybackBps, uint16 forwardBps, uint16 operationsBps);
    event DestinationsSet(address buyback, address forwardFund, address operations);

    error ZeroAddress();
    error SharesMustSumTo100();
    error EthTransferFailed();

    constructor(address owner_, address buyback_, address forwardFund_, address operations_) Ownable(owner_) {
        _setDestinations(buyback_, forwardFund_, operations_);
    }

    receive() external payable {}

    /// @notice Split the whole balance between the three destinations.
    function split() external nonReentrant {
        uint256 bal = address(this).balance;
        if (bal == 0) return;
        uint256 toBuyback = (bal * buybackBps) / BPS;
        uint256 toForward = (bal * forwardBps) / BPS;
        uint256 toOps = bal - toBuyback - toForward;

        totalToBuyback += toBuyback;
        totalToForwardFund += toForward;
        totalToOperations += toOps;

        _send(buyback, toBuyback);
        _send(forwardFund, toForward);
        _send(operations, toOps);
        emit Split(toBuyback, toForward, toOps);
    }

    function setShares(uint16 buybackBps_, uint16 forwardBps_, uint16 operationsBps_) external onlyOwner {
        if (uint256(buybackBps_) + forwardBps_ + operationsBps_ != BPS) revert SharesMustSumTo100();
        buybackBps = buybackBps_;
        forwardBps = forwardBps_;
        operationsBps = operationsBps_;
        emit SharesSet(buybackBps_, forwardBps_, operationsBps_);
    }

    function setDestinations(address buyback_, address forwardFund_, address operations_) external onlyOwner {
        _setDestinations(buyback_, forwardFund_, operations_);
    }

    function _setDestinations(address buyback_, address forwardFund_, address operations_) internal {
        if (buyback_ == address(0) || forwardFund_ == address(0) || operations_ == address(0)) revert ZeroAddress();
        buyback = buyback_;
        forwardFund = forwardFund_;
        operations = operations_;
        emit DestinationsSet(buyback_, forwardFund_, operations_);
    }

    function _send(address to, uint256 amount) internal {
        if (amount == 0) return;
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert EthTransferFailed();
    }
}
