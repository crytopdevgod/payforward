// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IMigrator} from "../interfaces/IMigrator.sol";
import {IUniswapV2Router02, IUniswapV2Factory, IUniswapV2Pair} from "../interfaces/IUniswapV2.sol";

/// @title UniswapV2Migrator
/// @notice Adds a graduated token's reserve to a Uniswap-V2-style pool and locks the LP
///         tokens forever by sending them to the dead address.
/// @dev Works with any V2 fork's router. Which DEX we use on Robinhood Chain is still open.
///      If someone already seeded the pair at a manipulated price, this reverts instead of
///      adding liquidity at that price; the launchpad then keeps the reserve and the team
///      multisig can switch to a migrator that handles it.
contract UniswapV2Migrator is IMigrator {
    using SafeERC20 for IERC20;

    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;

    IUniswapV2Router02 public immutable router;
    address public immutable launchpad;

    error OnlyLaunchpad();
    error PairAlreadySeeded();

    constructor(address router_, address launchpad_) {
        router = IUniswapV2Router02(router_);
        launchpad = launchpad_;
    }

    function migrate(address token, uint256 tokenAmount) external payable returns (address pool) {
        if (msg.sender != launchpad) revert OnlyLaunchpad();

        IUniswapV2Factory factory = IUniswapV2Factory(router.factory());
        pool = factory.getPair(token, router.WETH());
        if (pool != address(0) && IUniswapV2Pair(pool).totalSupply() > 0) revert PairAlreadySeeded();

        IERC20(token).forceApprove(address(router), tokenAmount);
        router.addLiquidityETH{value: msg.value}(token, tokenAmount, tokenAmount, msg.value, DEAD, block.timestamp);
        if (pool == address(0)) pool = factory.getPair(token, router.WETH());
    }
}
