// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";

/// @title PayForwardToken
/// @notice Plain fixed-supply ERC20 created for every launch. The whole supply is
///         minted once to the launchpad, which sells it on the bonding curve and
///         later moves the reserve to a DEX. No mint, no owner, no transfer tax.
contract PayForwardToken is ERC20, ERC20Burnable {
    uint256 public constant TOTAL_SUPPLY = 1_000_000_000 ether;

    /// @notice The wallet that launched this token. Informational only.
    address public immutable creator;
    /// @notice Optional link to off-chain metadata (image, description, socials).
    string public metadataURI;

    constructor(
        string memory name_,
        string memory symbol_,
        string memory metadataURI_,
        address creator_,
        address launchpad_
    ) ERC20(name_, symbol_) {
        creator = creator_;
        metadataURI = metadataURI_;
        _mint(launchpad_, TOTAL_SUPPLY);
    }
}
