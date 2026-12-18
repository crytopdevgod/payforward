// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {PayForwardToken} from "./PayForwardToken.sol";
import {IMigrator} from "./interfaces/IMigrator.sol";

/// @title PayForwardLaunchpad
/// @notice Free token launches on a constant-product bonding curve with virtual reserves.
///         Every trade pays a 0.30% protocol fee (sent to the FeeSplitter: buyback, Forward
///         Fund, operations) plus an optional creator fee of up to 0.50%. Creators can choose
///         to pay part of their creator fee forward into the Forward Fund.
///         When the 800M curve supply is sold, the curve closes and the raised ETH plus the
///         200M reserve go to DEX liquidity through a pluggable migrator.
/// @dev    The owner (the team multisig) can change where fees go and which migrator is used,
///         and can tune the starting curve for NEW launches. It cannot touch any curve's ETH
///         or tokens, change an existing token's fees, or stop people selling.
contract PayForwardLaunchpad is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ---------------------------------------------------------------- constants

    uint256 public constant BPS = 10_000;
    uint256 public constant PROTOCOL_FEE_BPS = 30; // 0.30%
    uint256 public constant MAX_CREATOR_FEE_BPS = 50; // 0.50%  (total cap 0.80%)
    uint256 public constant CURVE_SUPPLY = 800_000_000 ether;
    uint256 public constant LIQUIDITY_SUPPLY = 200_000_000 ether;

    // ---------------------------------------------------------------- types

    struct Curve {
        address creator;
        address feeRecipient; // where this token's creator fee is paid (creator can change it)
        uint16 creatorFeeBps; // fixed at launch, 0..50
        uint16 forwardShareBps; // share of the creator fee paid forward to the Forward Fund, 0..10000
        bool complete; // curve sold out, trading on the curve closed
        bool migrated; // liquidity moved to the DEX
        uint256 virtualEth; // current ETH reserve, including the virtual part
        uint256 virtualToken; // current token reserve, including the virtual part
        uint256 realEth; // ETH actually held for this curve
        uint256 tokensSold; // tokens currently out of the curve
        uint256 volumeEth; // gross ETH traded, for the Forward Board
        uint256 forwardedEth; // creator fees this token paid forward, for badges
    }

    // ---------------------------------------------------------------- state

    mapping(address token => Curve) internal _curves;
    address[] public allTokens;

    uint256 public initialVirtualEth;
    uint256 public initialVirtualToken;

    address public feeSplitter;
    address public forwardFund;
    address public migrator;
    bool public launchesPaused;

    uint256 public protocolFeesPending;
    uint256 public forwardFeesPending;
    mapping(address recipient => uint256) public creatorFeesPending;

    // Forward Board totals
    uint256 public totalVolumeEth;
    uint256 public totalProtocolFees;
    uint256 public totalCreatorFees;
    uint256 public totalForwardedFees;

    // ---------------------------------------------------------------- events

    event TokenLaunched(
        address indexed token,
        address indexed creator,
        string name,
        string symbol,
        string metadataURI,
        uint16 creatorFeeBps,
        uint16 forwardShareBps
    );
    event Trade(
        address indexed token,
        address indexed trader,
        bool isBuy,
        uint256 ethAmount,
        uint256 tokenAmount,
        uint256 protocolFee,
        uint256 creatorFee,
        uint256 virtualEth,
        uint256 virtualToken
    );
    event CurveCompleted(address indexed token, uint256 realEth);
    event Migrated(address indexed token, address indexed pool, uint256 ethAmount, uint256 tokenAmount);
    event ForwardShareChanged(address indexed token, uint16 forwardShareBps);
    event FeeRecipientChanged(address indexed token, address indexed recipient);
    event FeesDistributed(uint256 protocolFees, uint256 forwardFees);
    event CreatorFeesClaimed(address indexed recipient, uint256 amount);
    event FeeSplitterSet(address feeSplitter);
    event ForwardFundSet(address forwardFund);
    event MigratorSet(address migrator);
    event InitialReservesSet(uint256 virtualEth, uint256 virtualToken);
    event LaunchesPaused(bool paused);

    // ---------------------------------------------------------------- errors

    error ZeroAddress();
    error FeeTooHigh();
    error BadShare();
    error LaunchesArePaused();
    error UnknownToken();
    error CurveClosed();
    error CurveNotComplete();
    error AlreadyMigrated();
    error NoMigrator();
    error ZeroAmount();
    error Slippage();
    error NotFeeRecipient();
    error NotCreator();
    error EthTransferFailed();
    error BadReserves();

    // ---------------------------------------------------------------- setup

    constructor(address owner_, address feeSplitter_, address forwardFund_, uint256 virtualEth_, uint256 virtualToken_)
        Ownable(owner_)
    {
        if (feeSplitter_ == address(0) || forwardFund_ == address(0)) revert ZeroAddress();
        feeSplitter = feeSplitter_;
        forwardFund = forwardFund_;
        _setInitialReserves(virtualEth_, virtualToken_);
    }

    // ---------------------------------------------------------------- launch

    /// @notice Launch a token. Free apart from gas. Send ETH to make a first buy in the same
    ///         transaction, at the same curve price as everyone else.
    function launch(
        string calldata name,
        string calldata symbol,
        string calldata metadataURI,
        uint16 creatorFeeBps,
        uint16 forwardShareBps,
        uint256 minTokensOut
    ) external payable nonReentrant returns (address token) {
        if (launchesPaused) revert LaunchesArePaused();
        if (creatorFeeBps > MAX_CREATOR_FEE_BPS) revert FeeTooHigh();
        if (forwardShareBps > BPS) revert BadShare();

        token = address(new PayForwardToken(name, symbol, metadataURI, msg.sender, address(this)));

        Curve storage c = _curves[token];
        c.creator = msg.sender;
        c.feeRecipient = msg.sender;
        c.creatorFeeBps = creatorFeeBps;
        c.forwardShareBps = forwardShareBps;
        c.virtualEth = initialVirtualEth;
        c.virtualToken = initialVirtualToken;
        allTokens.push(token);

        emit TokenLaunched(token, msg.sender, name, symbol, metadataURI, creatorFeeBps, forwardShareBps);

        if (msg.value > 0) _buy(token, c, msg.value, minTokensOut);
    }

    // ---------------------------------------------------------------- trading

    /// @notice Buy tokens with ETH. If the buy would sell out the curve, only the needed
    ///         ETH is used and the rest is refunded.
    function buy(address token, uint256 minTokensOut) external payable nonReentrant returns (uint256 tokensOut) {
        Curve storage c = _curve(token);
        if (msg.value == 0) revert ZeroAmount();
        tokensOut = _buy(token, c, msg.value, minTokensOut);
    }

    /// @notice Sell tokens back to the curve. Needs an approval for `tokenAmount` first.
    function sell(address token, uint256 tokenAmount, uint256 minEthOut)
        external
        nonReentrant
        returns (uint256 ethOut)
    {
        Curve storage c = _curve(token);
        if (c.complete) revert CurveClosed();
        if (tokenAmount == 0) revert ZeroAmount();

        uint256 grossOut = _sellOut(c.virtualEth, c.virtualToken, tokenAmount);
        if (grossOut > c.realEth) revert BadReserves();
        (uint256 protocolFee, uint256 creatorFee) = _fees(c, grossOut);
        ethOut = grossOut - protocolFee - creatorFee;
        if (ethOut < minEthOut || ethOut == 0) revert Slippage();

        c.virtualEth -= grossOut;
        c.virtualToken += tokenAmount;
        c.realEth -= grossOut;
        c.tokensSold -= tokenAmount;
        c.volumeEth += grossOut;
        totalVolumeEth += grossOut;
        _accrueFees(c, protocolFee, creatorFee);

        IERC20(token).safeTransferFrom(msg.sender, address(this), tokenAmount);
        _sendEth(msg.sender, ethOut);

        emit Trade(
            token, msg.sender, false, grossOut, tokenAmount, protocolFee, creatorFee, c.virtualEth, c.virtualToken
        );
    }

    function _buy(address token, Curve storage c, uint256 ethIn, uint256 minTokensOut)
        internal
        returns (uint256 tokensOut)
    {
        if (c.complete) revert CurveClosed();

        uint256 feeBps = PROTOCOL_FEE_BPS + c.creatorFeeBps;
        uint256 gross = ethIn;
        uint256 net = gross - (gross * feeBps) / BPS;
        uint256 remaining = CURVE_SUPPLY - c.tokensSold;

        tokensOut = _buyOut(c.virtualEth, c.virtualToken, net);
        if (tokensOut >= remaining) {
            // Last buy: take exactly what sells out the curve and refund the rest.
            tokensOut = remaining;
            net = _divUp(c.virtualEth * c.virtualToken, c.virtualToken - remaining) - c.virtualEth;
            gross = _divUp(net * BPS, BPS - feeBps);
            if (gross > ethIn) gross = ethIn; // rounding guard
            c.complete = true;
        }
        if (tokensOut == 0 || tokensOut < minTokensOut) revert Slippage();

        uint256 fee = gross - net;
        uint256 protocolFee = (fee * PROTOCOL_FEE_BPS) / feeBps;
        uint256 creatorFee = fee - protocolFee;

        c.virtualEth += net;
        c.virtualToken -= tokensOut;
        c.realEth += net;
        c.tokensSold += tokensOut;
        c.volumeEth += gross;
        totalVolumeEth += gross;
        _accrueFees(c, protocolFee, creatorFee);

        IERC20(token).safeTransfer(msg.sender, tokensOut);
        if (ethIn > gross) _sendEth(msg.sender, ethIn - gross);

        emit Trade(token, msg.sender, true, gross, tokensOut, protocolFee, creatorFee, c.virtualEth, c.virtualToken);
        if (c.complete) emit CurveCompleted(token, c.realEth);
    }

    // ---------------------------------------------------------------- graduation

    /// @notice Move a sold-out curve's ETH and the 200M reserve into DEX liquidity.
    ///         Anyone can call it. If the migrator reverts (for example because someone
    ///         seeded the pool at a bad price first), nothing changes and the owner can
    ///         set a different migrator.
    function migrate(address token) external nonReentrant returns (address pool) {
        Curve storage c = _curve(token);
        if (!c.complete) revert CurveNotComplete();
        if (c.migrated) revert AlreadyMigrated();
        if (migrator == address(0)) revert NoMigrator();

        c.migrated = true;
        uint256 ethAmount = c.realEth;
        c.realEth = 0;

        IERC20(token).safeTransfer(migrator, LIQUIDITY_SUPPLY);
        pool = IMigrator(migrator).migrate{value: ethAmount}(token, LIQUIDITY_SUPPLY);

        emit Migrated(token, pool, ethAmount, LIQUIDITY_SUPPLY);
    }

    // ---------------------------------------------------------------- fees

    /// @notice Push pending protocol fees to the FeeSplitter and paid-forward creator fees
    ///         to the Forward Fund. Anyone can call it.
    function distributeFees() external nonReentrant {
        uint256 protocolFees = protocolFeesPending;
        uint256 forwardFees = forwardFeesPending;
        protocolFeesPending = 0;
        forwardFeesPending = 0;
        if (protocolFees > 0) _sendEth(feeSplitter, protocolFees);
        if (forwardFees > 0) _sendEth(forwardFund, forwardFees);
        emit FeesDistributed(protocolFees, forwardFees);
    }

    /// @notice Withdraw creator fees owed to the caller across all their tokens.
    function claimCreatorFees() external nonReentrant returns (uint256 amount) {
        amount = creatorFeesPending[msg.sender];
        if (amount == 0) revert ZeroAmount();
        creatorFeesPending[msg.sender] = 0;
        _sendEth(msg.sender, amount);
        emit CreatorFeesClaimed(msg.sender, amount);
    }

    /// @notice Pay It Forward: the creator sets what share of their creator fee goes to the
    ///         Forward Fund from now on. It can be raised or lowered at any time.
    function setForwardShare(address token, uint16 forwardShareBps) external {
        Curve storage c = _curve(token);
        if (msg.sender != c.creator) revert NotCreator();
        if (forwardShareBps > BPS) revert BadShare();
        c.forwardShareBps = forwardShareBps;
        emit ForwardShareChanged(token, forwardShareBps);
    }

    /// @notice Point a token's creator fee at another wallet (for example a split contract).
    function setFeeRecipient(address token, address recipient) external {
        Curve storage c = _curve(token);
        if (msg.sender != c.feeRecipient) revert NotFeeRecipient();
        if (recipient == address(0)) revert ZeroAddress();
        c.feeRecipient = recipient;
        emit FeeRecipientChanged(token, recipient);
    }

    function _accrueFees(Curve storage c, uint256 protocolFee, uint256 creatorFee) internal {
        protocolFeesPending += protocolFee;
        totalProtocolFees += protocolFee;
        if (creatorFee > 0) {
            uint256 forwarded = (creatorFee * c.forwardShareBps) / BPS;
            uint256 kept = creatorFee - forwarded;
            if (forwarded > 0) {
                forwardFeesPending += forwarded;
                c.forwardedEth += forwarded;
                totalForwardedFees += forwarded;
            }
            if (kept > 0) creatorFeesPending[c.feeRecipient] += kept;
            totalCreatorFees += creatorFee;
        }
    }

    function _fees(Curve storage c, uint256 grossEth) internal view returns (uint256 protocolFee, uint256 creatorFee) {
        protocolFee = (grossEth * PROTOCOL_FEE_BPS) / BPS;
        creatorFee = (grossEth * c.creatorFeeBps) / BPS;
    }

    // ---------------------------------------------------------------- views

    function curveOf(address token) external view returns (Curve memory) {
        return _curves[token];
    }

    function tokenCount() external view returns (uint256) {
        return allTokens.length;
    }

    /// @notice Newest-first page of launched tokens, for the website.
    function tokensPage(uint256 offset, uint256 limit) external view returns (address[] memory page) {
        uint256 n = allTokens.length;
        if (offset >= n) return new address[](0);
        uint256 count = n - offset < limit ? n - offset : limit;
        page = new address[](count);
        for (uint256 i; i < count; ++i) {
            page[i] = allTokens[n - 1 - offset - i];
        }
    }

    /// @notice Tokens out (after fees) for `ethIn`, and the ETH actually used if the buy sells out the curve.
    function quoteBuy(address token, uint256 ethIn) external view returns (uint256 tokensOut, uint256 ethUsed) {
        Curve storage c = _curve(token);
        if (c.complete) return (0, 0);
        uint256 feeBps = PROTOCOL_FEE_BPS + c.creatorFeeBps;
        uint256 net = ethIn - (ethIn * feeBps) / BPS;
        uint256 remaining = CURVE_SUPPLY - c.tokensSold;
        tokensOut = _buyOut(c.virtualEth, c.virtualToken, net);
        ethUsed = ethIn;
        if (tokensOut >= remaining) {
            tokensOut = remaining;
            net = _divUp(c.virtualEth * c.virtualToken, c.virtualToken - remaining) - c.virtualEth;
            ethUsed = _divUp(net * BPS, BPS - feeBps);
            if (ethUsed > ethIn) ethUsed = ethIn;
        }
    }

    /// @notice ETH out (after fees) for selling `tokenAmount`.
    function quoteSell(address token, uint256 tokenAmount) external view returns (uint256 ethOut) {
        Curve storage c = _curve(token);
        if (c.complete) return 0;
        uint256 grossOut = _sellOut(c.virtualEth, c.virtualToken, tokenAmount);
        if (grossOut > c.realEth) return 0;
        (uint256 protocolFee, uint256 creatorFee) = _fees(c, grossOut);
        ethOut = grossOut - protocolFee - creatorFee;
    }

    /// @notice Spot price in wei per whole token (1e18 units).
    function priceOf(address token) external view returns (uint256) {
        Curve storage c = _curve(token);
        return (c.virtualEth * 1 ether) / c.virtualToken;
    }

    // ---------------------------------------------------------------- owner

    function setFeeSplitter(address feeSplitter_) external onlyOwner {
        if (feeSplitter_ == address(0)) revert ZeroAddress();
        feeSplitter = feeSplitter_;
        emit FeeSplitterSet(feeSplitter_);
    }

    function setForwardFund(address forwardFund_) external onlyOwner {
        if (forwardFund_ == address(0)) revert ZeroAddress();
        forwardFund = forwardFund_;
        emit ForwardFundSet(forwardFund_);
    }

    function setMigrator(address migrator_) external onlyOwner {
        migrator = migrator_;
        emit MigratorSet(migrator_);
    }

    /// @notice Starting curve for launches made after this call. Existing curves keep theirs.
    function setInitialReserves(uint256 virtualEth_, uint256 virtualToken_) external onlyOwner {
        _setInitialReserves(virtualEth_, virtualToken_);
    }

    function setLaunchesPaused(bool paused) external onlyOwner {
        launchesPaused = paused;
        emit LaunchesPaused(paused);
    }

    // ---------------------------------------------------------------- internal helpers

    function _setInitialReserves(uint256 virtualEth_, uint256 virtualToken_) internal {
        // The virtual token reserve must exceed the curve supply, or the curve could never sell out.
        if (virtualEth_ == 0 || virtualToken_ <= CURVE_SUPPLY) revert BadReserves();
        initialVirtualEth = virtualEth_;
        initialVirtualToken = virtualToken_;
        emit InitialReservesSet(virtualEth_, virtualToken_);
    }

    function _curve(address token) internal view returns (Curve storage c) {
        c = _curves[token];
        if (c.creator == address(0)) revert UnknownToken();
    }

    /// @dev Tokens out for `ethIn`, rounding in the pool's favour.
    function _buyOut(uint256 x, uint256 y, uint256 ethIn) internal pure returns (uint256) {
        return y - _divUp(x * y, x + ethIn);
    }

    /// @dev ETH out for `tokenIn`, rounding in the pool's favour.
    function _sellOut(uint256 x, uint256 y, uint256 tokenIn) internal pure returns (uint256) {
        return x - _divUp(x * y, y + tokenIn);
    }

    function _divUp(uint256 a, uint256 b) internal pure returns (uint256) {
        return a == 0 ? 0 : (a - 1) / b + 1;
    }

    function _sendEth(address to, uint256 amount) internal {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert EthTransferFailed();
    }
}
