// Network and contract addresses. Fill in after deploying (the deploy script prints them).
// Runs against the local Anvil demo on localhost, and Robinhood Chain mainnet anywhere else.
// Override with ?net=testnet (or mainnet / local) in the URL.
const forced = new URLSearchParams(location.search).get("net");
const isLocalHost = ["localhost", "127.0.0.1"].includes(location.hostname);
export const ACTIVE = ["mainnet", "testnet", "local"].includes(forced) ? forced : isLocalHost ? "local" : "mainnet";

export const NETWORKS = {
  mainnet: {
    name: "Robinhood Chain",
    chainId: 4663,
    rpc: "https://rpc.mainnet.chain.robinhood.com",
    explorer: "https://robinhoodchain.blockscout.com",
    contracts: { launchpad: "", feeSplitter: "", forwardFund: "", buyback: "" },
  },
  testnet: {
    name: "Robinhood Chain Testnet",
    chainId: 46630,
    rpc: "", // add the testnet RPC from docs.robinhood.com/chain
    explorer: "",
    contracts: { launchpad: "", feeSplitter: "", forwardFund: "", buyback: "" },
  },
  local: {
    name: "Local (Anvil)",
    chainId: 31337,
    rpc: "http://127.0.0.1:8545",
    explorer: "",
    // Filled by script/LocalDemo.s.sol on a fresh Anvil (addresses are deterministic).
    contracts: {
      launchpad: "0xDc64a140Aa3E981100a9becA4E685f962f0cF6C9",
      feeSplitter: "0xCf7Ed3AccA5a467e9e704C703E8D87F634fB0Fc9",
      forwardFund: "0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512",
      buyback: "0x9fE46736679d2D9a65F0992F2272dE9f3c7fa6e0",
    },
  },
};

// Team wallets and their vesting contracts, published for transparency.
// Leave empty until the team agreement is signed.
export const TEAM = [
  // { name: "Slug", role: "Contracts", wallet: "0x...", vesting: "0x..." },
];
