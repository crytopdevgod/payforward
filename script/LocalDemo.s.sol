// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {PayForwardLaunchpad} from "../src/PayForwardLaunchpad.sol";
import {FeeSplitter} from "../src/FeeSplitter.sol";
import {ForwardFund} from "../src/ForwardFund.sol";
import {BuybackBurn} from "../src/BuybackBurn.sol";
import {UniswapV2Migrator} from "../src/migrators/UniswapV2Migrator.sol";
import {MockRouter} from "../test/mocks/MockV2.sol";

/// @notice Local-only: deploys everything against a mock DEX on Anvil and makes a few
///         launches and trades, so the website has something to show. Never use on a real chain.
contract LocalDemo is Script {
    function run() external {
        require(block.chainid == 31337, "local only");
        vm.startBroadcast();
        address me = msg.sender;

        MockRouter router = new MockRouter();
        ForwardFund fund = new ForwardFund(me);
        BuybackBurn buyback = new BuybackBurn(me, address(router));
        FeeSplitter splitter = new FeeSplitter(me, address(buyback), address(fund), me);
        PayForwardLaunchpad pad =
            new PayForwardLaunchpad(me, address(splitter), address(fund), 1.5 ether, 1_073_000_000 ether);
        pad.setMigrator(address(new UniswapV2Migrator(address(router), address(pad))));

        address frog = pad.launch{value: 0.2 ether}("Forward Frog", "FROG", "", 25, 2_000, 0);
        pad.buy{value: 1.3 ether}(frog, 0);
        address cat = pad.launch("Hood Cat", "HCAT", "", 50, 0, 0);
        pad.buy{value: 0.4 ether}(cat, 0);
        address done = pad.launch("Graduate", "GRAD", "", 10, 5_000, 0);
        pad.buy{value: 6 ether}(done, 0);
        pad.migrate(done);
        pad.distributeFees();
        splitter.split();
        vm.stopBroadcast();

        console.log("launchpad   ", address(pad));
        console.log("feeSplitter ", address(splitter));
        console.log("forwardFund ", address(fund));
        console.log("buyback     ", address(buyback));
    }
}
