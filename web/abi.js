export const LAUNCHPAD_ABI = [
  "function launch(string name,string symbol,string metadataURI,uint16 creatorFeeBps,uint16 forwardShareBps,uint256 minTokensOut) payable returns (address)",
  "function buy(address token,uint256 minTokensOut) payable returns (uint256)",
  "function sell(address token,uint256 tokenAmount,uint256 minEthOut) returns (uint256)",
  "function migrate(address token) returns (address)",
  "function distributeFees()",
  "function claimCreatorFees() returns (uint256)",
  "function setForwardShare(address token,uint16 forwardShareBps)",
  "function curveOf(address token) view returns (tuple(address creator,address feeRecipient,uint16 creatorFeeBps,uint16 forwardShareBps,bool complete,bool migrated,uint256 virtualEth,uint256 virtualToken,uint256 realEth,uint256 tokensSold,uint256 volumeEth,uint256 forwardedEth))",
  "function tokenCount() view returns (uint256)",
  "function tokensPage(uint256 offset,uint256 limit) view returns (address[])",
  "function quoteBuy(address token,uint256 ethIn) view returns (uint256 tokensOut,uint256 ethUsed)",
  "function quoteSell(address token,uint256 tokenAmount) view returns (uint256)",
  "function priceOf(address token) view returns (uint256)",
  "function creatorFeesPending(address) view returns (uint256)",
  "function totalVolumeEth() view returns (uint256)",
  "function totalProtocolFees() view returns (uint256)",
  "function totalCreatorFees() view returns (uint256)",
  "function totalForwardedFees() view returns (uint256)",
  "function CURVE_SUPPLY() view returns (uint256)",
  "event TokenLaunched(address indexed token,address indexed creator,string name,string symbol,string metadataURI,uint16 creatorFeeBps,uint16 forwardShareBps)",
];

export const TOKEN_ABI = [
  "function name() view returns (string)",
  "function symbol() view returns (string)",
  "function metadataURI() view returns (string)",
  "function balanceOf(address) view returns (uint256)",
  "function allowance(address,address) view returns (uint256)",
  "function approve(address,uint256) returns (bool)",
];

export const FUND_ABI = [
  "function totalReceived() view returns (uint256)",
  "function totalPaid() view returns (uint256)",
  "function committed() view returns (uint256)",
  "function grantCount() view returns (uint256)",
];

export const BUYBACK_ABI = [
  "function totalEthSpent() view returns (uint256)",
  "function totalPayfBurned() view returns (uint256)",
];
