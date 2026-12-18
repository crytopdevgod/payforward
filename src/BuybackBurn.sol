// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {IUniswapV2Router02} from "./interfaces/IUniswapV2.sol";

/// @title BuybackBurn
/// @notice Collects the buyback share of protocol fees and uses it to buy PAYF on the open
///         market and burn it. Buys happen in batches (not on every trade) to save gas and
///         limit front-running. Only the owner or a named keeper can execute, and every
///         buy needs a minimum output, so a buy can't be sandwiched for free.
/// @dev Buybacks don't guarantee the price goes up. This contract only does what it says.
contract BuybackBurn is Ownable2Step, ReentrancyGuard {
    IUniswapV2Router02 public router;
    ERC20Burnable public payf;
    address public keeper;

    uint256 public totalEthSpent;
    uint256 public totalPayfBurned;

    event BoughtAndBurned(uint256 ethSpent, uint256 payfBurned);
    event PayfSet(address payf);
    event RouterSet(address router);
    event KeeperSet(address keeper);

    error NotAuthorized();
    error PayfAlreadySet();
    error PayfNotSet();
    error ZeroAddress();
    error MinOutRequired();
    error NotEnoughEth();

    constructor(address owner_, address router_) Ownable(owner_) {
        router = IUniswapV2Router02(router_);
    }

    receive() external payable {}

    /// @notice Spend `ethAmount` buying PAYF and burn everything bought.
    function buyAndBurn(uint256 ethAmount, uint256 minPayfOut, uint256 deadline) external nonReentrant {
        if (msg.sender != owner() && msg.sender != keeper) revert NotAuthorized();
        if (address(payf) == address(0)) revert PayfNotSet();
        if (minPayfOut == 0) revert MinOutRequired();
        if (ethAmount == 0 || ethAmount > address(this).balance) revert NotEnoughEth();

        address[] memory path = new address[](2);
        path[0] = router.WETH();
        path[1] = address(payf);

        uint256 before = payf.balanceOf(address(this));
        router.swapExactETHForTokens{value: ethAmount}(minPayfOut, path, address(this), deadline);
        uint256 bought = payf.balanceOf(address(this)) - before;

        payf.burn(bought);
        totalEthSpent += ethAmount;
        totalPayfBurned += bought;
        emit BoughtAndBurned(ethAmount, bought);
    }

    /// @notice PAYF itself launches on Pay Forward, so its address is set once after launch.
    function setPayf(address payf_) external onlyOwner {
        if (address(payf) != address(0)) revert PayfAlreadySet();
        if (payf_ == address(0)) revert ZeroAddress();
        payf = ERC20Burnable(payf_);
        emit PayfSet(payf_);
    }

    function setRouter(address router_) external onlyOwner {
        if (router_ == address(0)) revert ZeroAddress();
        router = IUniswapV2Router02(router_);
        emit RouterSet(router_);
    }

    function setKeeper(address keeper_) external onlyOwner {
        keeper = keeper_;
        emit KeeperSet(keeper_);
    }
}
