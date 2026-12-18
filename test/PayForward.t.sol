// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PayForwardLaunchpad} from "../src/PayForwardLaunchpad.sol";
import {PayForwardToken} from "../src/PayForwardToken.sol";
import {FeeSplitter} from "../src/FeeSplitter.sol";
import {ForwardFund} from "../src/ForwardFund.sol";
import {BuybackBurn} from "../src/BuybackBurn.sol";
import {TeamVesting} from "../src/TeamVesting.sol";
import {UniswapV2Migrator} from "../src/migrators/UniswapV2Migrator.sol";
import {MockRouter, MockFactory} from "./mocks/MockV2.sol";

contract PayForwardTest is Test {
    PayForwardLaunchpad pad;
    FeeSplitter splitter;
    ForwardFund fund;
    BuybackBurn buyback;
    UniswapV2Migrator migrator;
    MockRouter router;

    address multisig = makeAddr("multisig");
    address ops = makeAddr("operations");
    address creator = makeAddr("creator");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    uint256 constant VE = 1.5 ether;
    uint256 constant VT = 1_073_000_000 ether;

    function setUp() public {
        router = new MockRouter();
        fund = new ForwardFund(multisig);
        buyback = new BuybackBurn(multisig, address(router));
        splitter = new FeeSplitter(multisig, address(buyback), address(fund), ops);
        pad = new PayForwardLaunchpad(multisig, address(splitter), address(fund), VE, VT);
        migrator = new UniswapV2Migrator(address(router), address(pad));
        vm.prank(multisig);
        pad.setMigrator(address(migrator));

        vm.deal(creator, 100 ether);
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
    }

    function _launch(uint16 creatorFeeBps, uint16 forwardShareBps) internal returns (address token) {
        vm.prank(creator);
        token = pad.launch("Test", "TEST", "ipfs://meta", creatorFeeBps, forwardShareBps, 0);
    }

    /// The contract must always hold at least what it owes: curve ETH plus pending fees.
    function _assertSolvent(address[] memory tokens, address[] memory recipients) internal view {
        uint256 owed = pad.protocolFeesPending() + pad.forwardFeesPending();
        for (uint256 i; i < tokens.length; ++i) {
            owed += pad.curveOf(tokens[i]).realEth;
        }
        for (uint256 i; i < recipients.length; ++i) {
            owed += pad.creatorFeesPending(recipients[i]);
        }
        assertGe(address(pad).balance, owed, "launchpad insolvent");
    }

    // ------------------------------------------------------------ launch

    function test_LaunchIsFreeAndMintsFixedSupplyToLaunchpad() public {
        address token = _launch(50, 0);
        assertEq(IERC20(token).totalSupply(), 1_000_000_000 ether);
        assertEq(IERC20(token).balanceOf(address(pad)), 1_000_000_000 ether);
        assertEq(PayForwardToken(token).creator(), creator);
        assertEq(pad.tokenCount(), 1);
        assertEq(creator.balance, 100 ether, "launch should cost nothing but gas");
    }

    function test_CreatorFeeAboveCapReverts() public {
        vm.prank(creator);
        vm.expectRevert(PayForwardLaunchpad.FeeTooHigh.selector);
        pad.launch("Test", "TEST", "", 51, 0, 0);
    }

    function test_LaunchWithFirstBuyUsesSameCurve() public {
        vm.prank(creator);
        address token = pad.launch{value: 0.1 ether}("Test", "TEST", "", 0, 0, 0);
        uint256 creatorTokens = IERC20(token).balanceOf(creator);

        // A second token bought the same way by someone else gets the same amount.
        address token2 = _launch(0, 0);
        vm.prank(alice);
        pad.buy{value: 0.1 ether}(token2, 0);
        assertEq(IERC20(token2).balanceOf(alice), creatorTokens);
    }

    function test_PausedLaunchesRevert() public {
        vm.prank(multisig);
        pad.setLaunchesPaused(true);
        vm.prank(creator);
        vm.expectRevert(PayForwardLaunchpad.LaunchesArePaused.selector);
        pad.launch("Test", "TEST", "", 0, 0, 0);
    }

    // ------------------------------------------------------------ trading and fees

    function test_BuyChargesProtocolAndCreatorFees() public {
        address token = _launch(50, 0);
        (uint256 quoted,) = pad.quoteBuy(token, 1 ether);

        vm.prank(alice);
        uint256 out = pad.buy{value: 1 ether}(token, quoted);

        assertEq(out, quoted);
        assertEq(IERC20(token).balanceOf(alice), out);
        assertEq(pad.protocolFeesPending(), 0.003 ether, "0.30% protocol fee");
        assertEq(pad.creatorFeesPending(creator), 0.005 ether, "0.50% creator fee");
        assertEq(pad.curveOf(token).realEth, 0.992 ether);
    }

    function test_BuySlippageReverts() public {
        address token = _launch(0, 0);
        (uint256 quoted,) = pad.quoteBuy(token, 1 ether);
        vm.prank(alice);
        vm.expectRevert(PayForwardLaunchpad.Slippage.selector);
        pad.buy{value: 1 ether}(token, quoted + 1);
    }

    function test_SellReturnsEthMinusFees() public {
        address token = _launch(20, 0);
        vm.startPrank(alice);
        uint256 out = pad.buy{value: 1 ether}(token, 0);
        uint256 quotedEth = pad.quoteSell(token, out);
        IERC20(token).approve(address(pad), out);
        uint256 before = alice.balance;
        uint256 ethOut = pad.sell(token, out, quotedEth);
        vm.stopPrank();

        assertEq(ethOut, quotedEth);
        assertEq(alice.balance - before, ethOut);
        assertLt(ethOut, 1 ether, "round trip must lose the fees");
        assertEq(pad.curveOf(token).tokensSold, 0);
    }

    function test_PayItForwardSendsShareOfCreatorFeeToFund() public {
        address token = _launch(50, 4_000); // 40% of the creator fee paid forward
        vm.prank(alice);
        pad.buy{value: 1 ether}(token, 0);

        assertEq(pad.forwardFeesPending(), 0.002 ether);
        assertEq(pad.creatorFeesPending(creator), 0.003 ether);
        assertEq(pad.curveOf(token).forwardedEth, 0.002 ether);

        pad.distributeFees();
        assertEq(address(fund).balance, 0.002 ether);
        assertEq(address(splitter).balance, 0.003 ether);
    }

    function test_OnlyCreatorChangesForwardShare() public {
        address token = _launch(50, 0);
        vm.prank(alice);
        vm.expectRevert(PayForwardLaunchpad.NotCreator.selector);
        pad.setForwardShare(token, 5_000);

        vm.prank(creator);
        pad.setForwardShare(token, 5_000);
        assertEq(pad.curveOf(token).forwardShareBps, 5_000);
    }

    function test_CreatorClaimsFeesAndCanRedirect() public {
        address token = _launch(50, 0);
        address split = makeAddr("creatorSplit");
        vm.prank(creator);
        pad.setFeeRecipient(token, split);

        vm.prank(alice);
        pad.buy{value: 1 ether}(token, 0);
        assertEq(pad.creatorFeesPending(creator), 0);
        assertEq(pad.creatorFeesPending(split), 0.005 ether);

        vm.prank(split);
        pad.claimCreatorFees();
        assertEq(split.balance, 0.005 ether);
    }

    function test_SplitterSends50_30_20() public {
        vm.deal(address(splitter), 1 ether);
        splitter.split();
        assertEq(address(buyback).balance, 0.5 ether);
        assertEq(address(fund).balance, 0.3 ether);
        assertEq(ops.balance, 0.2 ether);
    }

    function test_SplitterSharesMustSumTo100() public {
        vm.prank(multisig);
        vm.expectRevert(FeeSplitter.SharesMustSumTo100.selector);
        splitter.setShares(7_000, 3_000, 1_000);

        vm.prank(multisig);
        splitter.setShares(7_000, 2_000, 1_000);
        assertEq(splitter.buybackBps(), 7_000);
    }

    // ------------------------------------------------------------ graduation

    function test_SellOutRefundsExcessClosesCurveAndMigrates() public {
        address token = _launch(0, 0);
        uint256 aliceBefore = alice.balance;

        vm.prank(alice);
        pad.buy{value: 50 ether}(token, 0);

        PayForwardLaunchpad.Curve memory c = pad.curveOf(token);
        assertTrue(c.complete);
        assertEq(c.tokensSold, pad.CURVE_SUPPLY());
        assertEq(IERC20(token).balanceOf(alice), pad.CURVE_SUPPLY());
        uint256 spent = aliceBefore - alice.balance;
        assertLt(spent, 5 ether, "excess ETH must be refunded");
        assertApproxEqAbs(spent - pad.protocolFeesPending(), c.realEth, 1);

        // Curve is closed to trading.
        vm.prank(bob);
        vm.expectRevert(PayForwardLaunchpad.CurveClosed.selector);
        pad.buy{value: 1 ether}(token, 0);

        pad.migrate(token);
        assertEq(router.lastLiquidityTokens(), pad.LIQUIDITY_SUPPLY());
        assertEq(router.lastLiquidityEth(), c.realEth);
        assertEq(router.lastLiquidityTo(), migrator.DEAD(), "LP must be locked");
        assertEq(IERC20(token).balanceOf(address(pad)), 0);

        vm.expectRevert(PayForwardLaunchpad.AlreadyMigrated.selector);
        pad.migrate(token);
    }

    function test_MigrateBeforeSellOutReverts() public {
        address token = _launch(0, 0);
        vm.expectRevert(PayForwardLaunchpad.CurveNotComplete.selector);
        pad.migrate(token);
    }

    function test_MigrateRevertsIfPairWasSeededFirst() public {
        address token = _launch(0, 0);
        vm.prank(alice);
        pad.buy{value: 50 ether}(token, 0);

        // An attacker creates and seeds the pair before graduation.
        MockFactory f = router.factoryContract();
        address pair = f.createPair(token, router.WETH());
        (bool ok,) = pair.call(abi.encodeWithSignature("mint(address,uint256)", alice, 1));
        assertTrue(ok);

        vm.expectRevert(UniswapV2Migrator.PairAlreadySeeded.selector);
        pad.migrate(token);
        assertFalse(pad.curveOf(token).migrated, "state must be unchanged");
    }

    // ------------------------------------------------------------ fuzzing

    /// Buying then selling everything never returns more ETH than was paid, and the
    /// launchpad always holds what it owes.
    function testFuzz_RoundTripNeverProfits(uint96 ethIn, uint16 creatorFeeBps) public {
        ethIn = uint96(bound(ethIn, 1e9, 4 ether));
        creatorFeeBps = uint16(bound(creatorFeeBps, 0, 50));
        address token = _launch(creatorFeeBps, 0);

        vm.startPrank(alice);
        uint256 before = alice.balance;
        uint256 out = pad.buy{value: ethIn}(token, 0);
        IERC20(token).approve(address(pad), out);
        pad.sell(token, out, 0);
        vm.stopPrank();

        assertLe(alice.balance, before, "round trip made a profit");
        address[] memory tokens = new address[](1);
        tokens[0] = token;
        address[] memory recipients = new address[](1);
        recipients[0] = creator;
        _assertSolvent(tokens, recipients);
    }

    /// Many interleaved trades keep the launchpad solvent.
    function testFuzz_SolventAfterManyTrades(uint256 seed) public {
        address token = _launch(35, 2_500);
        address[2] memory traders = [alice, bob];
        for (uint256 i; i < 20; ++i) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            address t = traders[seed % 2];
            bool isBuy = (seed >> 8) % 3 != 0;
            if (pad.curveOf(token).complete) break;
            vm.startPrank(t);
            if (isBuy) {
                pad.buy{value: bound(seed >> 16, 1e12, 0.5 ether)}(token, 0);
            } else {
                uint256 bal = IERC20(token).balanceOf(t);
                uint256 amt = bal / 2;
                if (amt > 0) {
                    IERC20(token).approve(address(pad), amt);
                    pad.sell(token, amt, 0);
                }
            }
            vm.stopPrank();
        }
        address[] memory tokens = new address[](1);
        tokens[0] = token;
        address[] memory recipients = new address[](1);
        recipients[0] = creator;
        _assertSolvent(tokens, recipients);
    }

    // ------------------------------------------------------------ forward fund

    function test_GrantCappedAt10PercentOfFreeBalance() public {
        vm.deal(address(fund), 10 ether);
        uint256[] memory ms = new uint256[](2);
        ms[0] = 0.6 ether;
        ms[1] = 0.5 ether;

        vm.prank(multisig);
        vm.expectRevert(ForwardFund.GrantTooLarge.selector);
        fund.createGrant(alice, address(0), ms, "ipfs://grant");

        ms[1] = 0.4 ether; // total 1 ETH = 10%
        vm.prank(multisig);
        uint256 id = fund.createGrant(alice, address(0), ms, "ipfs://grant");
        assertEq(fund.committed(), 1 ether);
        // The committed ETH no longer counts toward the next grant's cap.
        assertEq(fund.maxNewGrant(), 0.9 ether);

        vm.prank(multisig);
        fund.releaseMilestone(id);
        assertEq(alice.balance, 100 ether + 0.6 ether);

        vm.prank(multisig);
        fund.cancelGrant(id);
        assertEq(fund.committed(), 0);
        vm.prank(multisig);
        vm.expectRevert(ForwardFund.GrantClosed.selector);
        fund.releaseMilestone(id);
    }

    function test_OnlyMultisigMakesGrants() public {
        vm.deal(address(fund), 10 ether);
        uint256[] memory ms = new uint256[](1);
        ms[0] = 0.1 ether;
        vm.prank(alice);
        vm.expectRevert();
        fund.createGrant(alice, address(0), ms, "");
    }

    // ------------------------------------------------------------ buyback

    function test_BuybackBurnsWhatItBuys() public {
        // Use a launched token as PAYF and give the mock router some to sell.
        address payf = _launch(0, 0);
        vm.prank(alice);
        pad.buy{value: 1 ether}(payf, 0);
        uint256 stock = IERC20(payf).balanceOf(alice);
        vm.prank(alice);
        IERC20(payf).transfer(address(router), stock);

        vm.startPrank(multisig);
        buyback.setPayf(payf);
        vm.deal(address(buyback), 1 ether);
        uint256 supplyBefore = IERC20(payf).totalSupply();

        vm.expectRevert(BuybackBurn.MinOutRequired.selector);
        buyback.buyAndBurn(0.01 ether, 0, block.timestamp);

        buyback.buyAndBurn(0.01 ether, 1, block.timestamp);
        vm.stopPrank();

        assertEq(buyback.totalPayfBurned(), 0.01 ether * router.rate());
        assertEq(IERC20(payf).totalSupply(), supplyBefore - buyback.totalPayfBurned());
    }

    function test_StrangerCannotBuyback() public {
        vm.prank(alice);
        vm.expectRevert(BuybackBurn.NotAuthorized.selector);
        buyback.buyAndBurn(1, 1, block.timestamp);
    }

    // ------------------------------------------------------------ vesting

    function test_TeamVestingCliffThenLinear() public {
        address token = _launch(0, 0);
        vm.prank(alice);
        pad.buy{value: 1 ether}(token, 0);

        uint64 cliffEnd = uint64(block.timestamp + 90 days);
        TeamVesting v = new TeamVesting(bob, cliffEnd, 365 days);
        uint256 amount = IERC20(token).balanceOf(alice);
        vm.prank(alice);
        IERC20(token).transfer(address(v), amount);

        vm.warp(cliffEnd - 1);
        assertEq(v.releasable(token), 0, "nothing before the cliff");

        vm.warp(cliffEnd + 365 days / 2);
        assertApproxEqRel(v.releasable(token), amount / 2, 1e15);

        vm.warp(cliffEnd + 365 days);
        v.release(token);
        assertEq(IERC20(token).balanceOf(bob), amount);
    }
}
