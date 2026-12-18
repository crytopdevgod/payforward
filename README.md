# Pay Forward

A low-fee token launchpad for Robinhood Chain. Launches are free, and every trade pays a 0.30% protocol fee split 50% PAYF buy-and-burn, 30% Forward Fund and 20% operations. Creators can add their own fee of up to 0.50% and choose to pay part of it forward into the fund.

## What's here

| Path | What it is |
| --- | --- |
| `src/PayForwardLaunchpad.sol` | Launches tokens and runs the bonding curves. Takes fees, closes a curve when it sells out, and hands liquidity to the migrator |
| `src/PayForwardToken.sol` | Plain fixed-supply ERC20 (1B), minted once to the launchpad. No owner, no mint, no tax |
| `src/FeeSplitter.sol` | Splits protocol fees 50 / 30 / 20 |
| `src/BuybackBurn.sol` | Buys PAYF on the DEX in batches and burns it |
| `src/ForwardFund.sol` | Milestone grants, each capped at 10% of the uncommitted balance |
| `src/TeamVesting.sol` | Team vesting (OpenZeppelin VestingWallet): cliff, then linear |
| `src/migrators/UniswapV2Migrator.sol` | Adds graduated liquidity to a V2-style DEX and burns the LP tokens |
| `script/Deploy.s.sol` | Deploys the full stack and hands ownership to the team multisig |
| `script/LocalDemo.s.sol` | Local-only demo data for the website |
| `web/` | The website: static HTML, CSS and JS, using ethers v6 from a CDN |

## Curve

- Supply is 1B: 800M sells on the curve and 200M goes to DEX liquidity at graduation.
- The curve is constant-product with virtual reserves. The defaults are 1.5 ETH and 1.073B tokens, so a curve raises about 4.4 ETH before it sells out. The multisig can tune the starting reserves for new launches only.
- The last buy only takes what it needs to sell out the curve and refunds the rest.

## What the team multisig can and can't do

It **can** change where fees go, change the fee split, pick the migrator, tune the curve for new launches, pause new launches, and approve and pay grants.

It **can't** touch any curve's ETH or tokens, change an existing token's fees, stop anyone selling, or mint tokens.

## Run it

```bash
npm install                      # OpenZeppelin contracts
forge build
forge test                       # 22 tests, including fuzz tests for solvency and round-trip profit
```

Local website with demo data:

```bash
anvil
forge script script/LocalDemo.s.sol --rpc-url http://127.0.0.1:8545 --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80   # Anvil's public test key
python -m http.server 5173 --directory web                                          # open http://127.0.0.1:5173
```

`web/config.js` already points at the addresses the demo script deploys on a fresh Anvil.

## Deploy to Robinhood Chain

1. Create the team Safe on Robinhood Chain, or check that Safe is supported there.
2. Choose the graduation DEX and find its V2-style router address.
3. Deploy:
   ```bash
   MULTISIG=0x... OPERATIONS=0x... DEX_ROUTER=0x... \
   forge script script/Deploy.s.sol --rpc-url https://rpc.mainnet.chain.robinhood.com --broadcast --account deployer
   ```
4. The multisig calls `acceptOwnership()` on all four contracts.
5. Put the printed addresses in `web/config.js` and set `ACTIVE = "mainnet"`.
6. Launch PAYF through the launchpad like any other token, then call `BuybackBurn.setPayf(payf)` from the multisig.
7. Deploy one `TeamVesting` per team member, send the team allocation into them, and list the wallets in `TEAM` in `web/config.js`.

Deploy to testnet (chain ID 46630) first. Its RPC URL isn't filled in yet; get it from docs.robinhood.com/chain.

## Open items before mainnet

- **Audit.** Nothing here has been audited. Get the launchpad, migrator and fund reviewed before real money goes in.
- **Graduation DEX.** Confirm which V2-style DEX exists on Robinhood Chain. For a V3 or V4 DEX, write a new `IMigrator`.
- **No fees after graduation.** Once a token moves to a plain V2 pool, Pay Forward stops earning on its trades. Earning there would need a hook-based DEX (such as Uniswap v4) or the platform running its own pools.
- **Pre-seeded pools.** If someone creates and funds the DEX pair before graduation, the migrator refuses to add liquidity at that price, and the reserve stays safe in the launchpad until the multisig switches migrators. Tokens donated to an empty pair still change the starting price slightly; the audit should look at this.
- **Grant conflicts.** The rule that signers don't approve grants to projects they hold is a team rule, not code.
- **Legal.** Get a crypto lawyer's opinion on PAYF (buybacks plus revenue) and on which regions to block, before launch.
- **Branding.** Robinhood has no token. Keep "Robinhood" out of the names and tickers, and keep the site's "not affiliated" line.
