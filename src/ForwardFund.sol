// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title ForwardFund
/// @notice Holds the Forward Fund's ETH and pays grants to new projects milestone by
///         milestone. The owner is the team multisig, so every grant needs the signers'
///         approval. Every grant, payout and cancellation is an on-chain event that the
///         Forward Board shows.
/// @dev Rules enforced here: a grant can't exceed 10% of the uncommitted balance at the
///      time it's made, and it pays out one milestone at a time. The conflict-of-interest
///      rule (signers don't approve grants to projects they hold) is a team rule, not code.
contract ForwardFund is Ownable2Step, ReentrancyGuard {
    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_GRANT_BPS = 1_000; // 10%

    struct Grant {
        address recipient;
        address project; // the launched token the grant supports, if any
        string uri; // application and milestone details off-chain
        uint256[] milestones; // amount per milestone, in wei
        uint256 nextMilestone;
        uint256 paid;
        bool cancelled;
    }

    Grant[] internal _grants;
    uint256 public committed; // approved but not yet paid
    uint256 public totalReceived;
    uint256 public totalPaid;

    event Received(address indexed from, uint256 amount);
    event GrantCreated(
        uint256 indexed id, address indexed recipient, address indexed project, uint256 total, string uri
    );
    event MilestonePaid(uint256 indexed id, uint256 milestone, uint256 amount);
    event GrantCancelled(uint256 indexed id, uint256 released);

    error ZeroAddress();
    error NoMilestones();
    error GrantTooLarge();
    error GrantClosed();
    error EthTransferFailed();

    constructor(address owner_) Ownable(owner_) {}

    receive() external payable {
        totalReceived += msg.value;
        emit Received(msg.sender, msg.value);
    }

    /// @notice What a new grant may total right now.
    function maxNewGrant() public view returns (uint256) {
        uint256 bal = address(this).balance;
        uint256 free = bal > committed ? bal - committed : 0;
        return (free * MAX_GRANT_BPS) / BPS;
    }

    function createGrant(address recipient, address project, uint256[] calldata milestones, string calldata uri)
        external
        onlyOwner
        returns (uint256 id)
    {
        if (recipient == address(0)) revert ZeroAddress();
        if (milestones.length == 0) revert NoMilestones();
        uint256 total;
        for (uint256 i; i < milestones.length; ++i) {
            total += milestones[i];
        }
        if (total == 0 || total > maxNewGrant()) revert GrantTooLarge();

        id = _grants.length;
        Grant storage g = _grants.push();
        g.recipient = recipient;
        g.project = project;
        g.uri = uri;
        g.milestones = milestones;
        committed += total;
        emit GrantCreated(id, recipient, project, total, uri);
    }

    /// @notice Pay the next milestone once the signers agree it was delivered.
    function releaseMilestone(uint256 id) external onlyOwner nonReentrant {
        Grant storage g = _grants[id];
        if (g.cancelled || g.nextMilestone >= g.milestones.length) revert GrantClosed();
        uint256 m = g.nextMilestone;
        uint256 amount = g.milestones[m];
        g.nextMilestone = m + 1;
        g.paid += amount;
        committed -= amount;
        totalPaid += amount;
        (bool ok,) = g.recipient.call{value: amount}("");
        if (!ok) revert EthTransferFailed();
        emit MilestonePaid(id, m, amount);
    }

    /// @notice Stop a grant. Unpaid milestones go back to the fund.
    function cancelGrant(uint256 id) external onlyOwner {
        Grant storage g = _grants[id];
        if (g.cancelled || g.nextMilestone >= g.milestones.length) revert GrantClosed();
        uint256 unpaid;
        for (uint256 i = g.nextMilestone; i < g.milestones.length; ++i) {
            unpaid += g.milestones[i];
        }
        g.cancelled = true;
        committed -= unpaid;
        emit GrantCancelled(id, unpaid);
    }

    function grantCount() external view returns (uint256) {
        return _grants.length;
    }

    function grant(uint256 id) external view returns (Grant memory) {
        return _grants[id];
    }
}
