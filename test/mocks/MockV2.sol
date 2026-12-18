// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockPair is ERC20 {
    constructor() ERC20("LP", "LP") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract MockFactory {
    mapping(address => mapping(address => address)) public pairs;

    function getPair(address a, address b) external view returns (address) {
        return pairs[a][b];
    }

    function createPair(address a, address b) public returns (address p) {
        p = address(new MockPair());
        pairs[a][b] = p;
        pairs[b][a] = p;
    }
}

/// @dev Minimal router: addLiquidityETH keeps the assets and mints LP 1:1 with ETH;
///      swaps pay out `rate` tokens per wei from its own balance.
contract MockRouter {
    MockFactory public immutable factoryContract;
    address public constant WETH_ADDR = address(0xEeeE);
    uint256 public rate = 1000;

    uint256 public lastLiquidityEth;
    uint256 public lastLiquidityTokens;
    address public lastLiquidityTo;

    constructor() {
        factoryContract = new MockFactory();
    }

    function factory() external view returns (address) {
        return address(factoryContract);
    }

    function WETH() external pure returns (address) {
        return WETH_ADDR;
    }

    function addLiquidityETH(address token, uint256 amountTokenDesired, uint256, uint256, address to, uint256)
        external
        payable
        returns (uint256, uint256, uint256)
    {
        IERC20(token).transferFrom(msg.sender, address(this), amountTokenDesired);
        address pair = factoryContract.getPair(token, WETH_ADDR);
        if (pair == address(0)) pair = factoryContract.createPair(token, WETH_ADDR);
        MockPair(pair).mint(to, msg.value);
        lastLiquidityEth = msg.value;
        lastLiquidityTokens = amountTokenDesired;
        lastLiquidityTo = to;
        return (amountTokenDesired, msg.value, msg.value);
    }

    function swapExactETHForTokens(uint256 amountOutMin, address[] calldata path, address to, uint256)
        external
        payable
        returns (uint256[] memory amounts)
    {
        uint256 out = msg.value * rate;
        require(out >= amountOutMin, "slippage");
        IERC20(path[1]).transfer(to, out);
        amounts = new uint256[](2);
        amounts[0] = msg.value;
        amounts[1] = out;
    }
}
