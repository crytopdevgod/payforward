// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {PayForwardLaunchpad} from "../src/PayForwardLaunchpad.sol";
import {FeeSplitter} from "../src/FeeSplitter.sol";
import {ForwardFund} from "../src/ForwardFund.sol";
import {BuybackBurn} from "../src/BuybackBurn.sol";
import {UniswapV2Migrator} from "../src/migrators/UniswapV2Migrator.sol";

/// @notice Deploys the full Pay Forward stack.
///
/// Env vars:
///   MULTISIG        team Safe that ends up owning everything (required)
///   OPERATIONS      wallet for the 20% operations share (required)
///   DEX_ROUTER      Uniswap-V2-style router on the target chain (optional; leave unset
///                   until the graduation DEX is chosen; the migrator is then skipped)
///   VIRTUAL_ETH     starting virtual ETH reserve, in wei (default 1.5 ETH)
///   VIRTUAL_TOKEN   starting virtual token reserve, in wei (default 1.073B tokens)
///
/// The deployer owns the contracts during setup, then hands ownership to MULTISIG.
/// Ownable2Step means the multisig must call acceptOwnership() on each contract.
contract Deploy is Script {
    function run() external {
        address multisig = vm.envAddress("MULTISIG");
        address operations = vm.envAddress("OPERATIONS");
        address router = vm.envOr("DEX_ROUTER", address(0));
        uint256 virtualEth = vm.envOr("VIRTUAL_ETH", uint256(1.5 ether));
        uint256 virtualToken = vm.envOr("VIRTUAL_TOKEN", uint256(1_073_000_000 ether));

        vm.startBroadcast();
        address deployer = msg.sender;

        ForwardFund fund = new ForwardFund(deployer);
        BuybackBurn buyback = new BuybackBurn(deployer, router);
        FeeSplitter splitter = new FeeSplitter(deployer, address(buyback), address(fund), operations);
        PayForwardLaunchpad pad =
            new PayForwardLaunchpad(deployer, address(splitter), address(fund), virtualEth, virtualToken);

        address migrator;
        if (router != address(0)) {
            migrator = address(new UniswapV2Migrator(router, address(pad)));
            pad.setMigrator(migrator);
        }

        fund.transferOwnership(multisig);
        buyback.transferOwnership(multisig);
        splitter.transferOwnership(multisig);
        pad.transferOwnership(multisig);
        vm.stopBroadcast();

        console.log("launchpad   ", address(pad));
        console.log("feeSplitter ", address(splitter));
        console.log("forwardFund ", address(fund));
        console.log("buyback     ", address(buyback));
        console.log("migrator    ", migrator);
        console.log("Next: the multisig calls acceptOwnership() on all four contracts.");
    }
}
