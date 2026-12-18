import { ethers } from "https://cdn.jsdelivr.net/npm/ethers@6.13.4/dist/ethers.min.js";
import { ACTIVE, NETWORKS, TEAM } from "./config.js";
import { LAUNCHPAD_ABI, TOKEN_ABI, FUND_ABI, BUYBACK_ABI } from "./abi.js";

const net = NETWORKS[ACTIVE];
const deployed = Boolean(net.contracts.launchpad);
const readProvider = net.rpc ? new ethers.JsonRpcProvider(net.rpc, net.chainId, { staticNetwork: true }) : null;

let signer = null;
let account = null;
const PAGE = 24;
let listOffset = 0;

const $ = (sel, root = document) => root.querySelector(sel);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

function launchpad(runner = readProvider) {
  return new ethers.Contract(net.contracts.launchpad, LAUNCHPAD_ABI, runner);
}
function token(addr, runner = readProvider) {
  return new ethers.Contract(addr, TOKEN_ABI, runner);
}

// ------------------------------------------------------------------ formatting

function fmtEth(wei, digits = 4) {
  const n = Number(ethers.formatEther(wei));
  if (n === 0) return "0 ETH";
  if (n < 0.0001) return "<0.0001 ETH";
  return `${n.toLocaleString(undefined, { maximumFractionDigits: digits })} ETH`;
}
function fmtTokens(wei) {
  const n = Number(ethers.formatUnits(wei, 18));
  if (n >= 1e9) return `${(n / 1e9).toFixed(2)}B`;
  if (n >= 1e6) return `${(n / 1e6).toFixed(2)}M`;
  if (n >= 1e3) return `${(n / 1e3).toFixed(1)}K`;
  return n.toLocaleString(undefined, { maximumFractionDigits: 2 });
}
const short = (a) => `${a.slice(0, 6)}…${a.slice(-4)}`;
const pct = (bps) => `${(Number(bps) / 100).toFixed(2).replace(/\.?0+$/, "")}%`;
const addrLink = (a) => (net.explorer ? `<a href="${net.explorer}/address/${a}" target="_blank" rel="noopener">${short(a)}</a>` : short(a));

function stat(label, value) {
  return `<div class="stat"><div class="label">${esc(label)}</div><div class="value">${esc(value)}</div></div>`;
}

// ------------------------------------------------------------------ wallet

async function connect() {
  if (!window.ethereum) {
    setStatusBanner("No wallet found. Install a browser wallet such as MetaMask or Rabby to trade.");
    return;
  }
  const browser = new ethers.BrowserProvider(window.ethereum);
  await browser.send("eth_requestAccounts", []);
  await ensureChain();
  signer = await browser.getSigner();
  account = await signer.getAddress();
  $("#connect").textContent = short(account);
  route();
}

async function ensureChain() {
  const hex = "0x" + net.chainId.toString(16);
  try {
    await window.ethereum.request({ method: "wallet_switchEthereumChain", params: [{ chainId: hex }] });
  } catch (e) {
    if (e.code === 4902 && net.rpc) {
      await window.ethereum.request({
        method: "wallet_addEthereumChain",
        params: [{
          chainId: hex,
          chainName: net.name,
          rpcUrls: [net.rpc],
          nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
          blockExplorerUrls: net.explorer ? [net.explorer] : [],
        }],
      });
    } else {
      throw e;
    }
  }
}

function requireSigner() {
  if (!signer) throw new Error("Connect your wallet first.");
  return signer;
}

function setStatusBanner(text) {
  const b = $("#banner");
  b.textContent = text;
  b.hidden = !text;
}

function errText(e) {
  return e?.shortMessage || e?.reason || e?.info?.error?.message || e?.message || String(e);
}

// ------------------------------------------------------------------ routing

function route() {
  const hash = location.hash.replace(/^#\/?/, "");
  const [page, arg] = hash.split("/");
  const name = page || "home";
  document.querySelectorAll("[data-route]").forEach((s) => (s.hidden = s.dataset.route !== name));
  document.querySelectorAll(".topbar nav a").forEach((a) => a.classList.toggle("active", a.getAttribute("href") === `#/${name}`));
  window.scrollTo(0, 0);

  const views = { home: renderHome, tokens: renderTokens, token: () => renderToken(arg), board: () => Promise.all([renderBoard(), renderLeaderboard()]), creator: renderCreator, launch: () => {}, how: () => {} };
  Promise.resolve((views[name] || renderHome)()).catch((e) => console.error(e));
}

// ------------------------------------------------------------------ data

async function boardNumbers() {
  if (!deployed || !readProvider) return null;
  const lp = launchpad();
  const fund = new ethers.Contract(net.contracts.forwardFund, FUND_ABI, readProvider);
  const bb = net.contracts.buyback ? new ethers.Contract(net.contracts.buyback, BUYBACK_ABI, readProvider) : null;
  const [volume, protocolFees, creatorFees, forwarded, count, fundBal, fundPaid, grants, burned] = await Promise.all([
    lp.totalVolumeEth(),
    lp.totalProtocolFees(),
    lp.totalCreatorFees(),
    lp.totalForwardedFees(),
    lp.tokenCount(),
    readProvider.getBalance(net.contracts.forwardFund),
    fund.totalPaid(),
    fund.grantCount(),
    bb ? bb.totalPayfBurned() : 0n,
  ]);
  return { volume, protocolFees, creatorFees, forwarded, count, fundBal, fundPaid, grants, burned };
}

async function renderHome() {
  const el = $("#home-stats");
  const n = await boardNumbers().catch(() => null);
  el.innerHTML = n
    ? stat("Tokens launched", n.count.toString()) + stat("Trading volume", fmtEth(n.volume, 2)) + stat("Forward Fund", fmtEth(n.fundBal, 2)) + stat("PAYF burned", fmtTokens(n.burned))
    : stat("Tokens launched", "—") + stat("Trading volume", "—") + stat("Forward Fund", "—") + stat("PAYF burned", "—");

  $("#team").innerHTML = TEAM.length
    ? `<table class="compare"><thead><tr><th>Team member</th><th>Role</th><th>Wallet</th><th>Vesting contract</th></tr></thead><tbody>${TEAM.map(
        (m) => `<tr><td>${esc(m.name)}</td><td>${esc(m.role)}</td><td>${addrLink(m.wallet)}</td><td>${addrLink(m.vesting)}</td></tr>`
      ).join("")}</tbody></table>`
    : `<p class="empty">Team wallets and vesting contracts will be listed here before launch.</p>`;
}

async function renderBoard() {
  const el = $("#board-stats");
  const n = await boardNumbers().catch(() => null);
  if (!n) {
    el.innerHTML = `<p class="empty" style="grid-column:1/-1">The board goes live once the contracts are deployed.</p>`;
    return;
  }
  el.innerHTML =
    stat("Total trading volume", fmtEth(n.volume, 2)) +
    stat("Protocol fees", fmtEth(n.protocolFees)) +
    stat("Creator fees earned", fmtEth(n.creatorFees)) +
    stat("Paid forward by creators", fmtEth(n.forwarded)) +
    stat("Forward Fund balance", fmtEth(n.fundBal)) +
    stat("Paid out in grants", fmtEth(n.fundPaid)) +
    stat("Grants made", n.grants.toString()) +
    stat("Tokens launched", n.count.toString()) +
    stat("PAYF burned", fmtTokens(n.burned));
}

async function renderLeaderboard() {
  const el = $("#leaderboard");
  if (!deployed) {
    el.innerHTML = `<p class="empty">The leaderboard goes live once the contracts are deployed.</p>`;
    return;
  }
  el.innerHTML = `<p class="muted">Loading…</p>`;
  const addrs = await launchpad().tokensPage(0, 500);
  const all = await Promise.all(addrs.map((a) => tokenSummary(a).catch(() => null)));
  const rows = all
    .filter((t) => t && (t.curve.forwardedEth > 0n || t.curve.forwardShareBps > 0))
    .sort((a, b) => (b.curve.forwardedEth > a.curve.forwardedEth ? 1 : b.curve.forwardedEth < a.curve.forwardedEth ? -1 : 0))
    .slice(0, 20);
  if (!rows.length) {
    el.innerHTML = `<p class="empty">No one has paid forward yet. <a href="#/launch">Launch a token</a> and be the first.</p>`;
    return;
  }
  el.innerHTML = `<table class="compare leaderboard"><thead><tr><th>#</th><th>Project</th><th>Share paid forward</th><th>Paid forward so far</th></tr></thead><tbody>${rows
    .map(
      (t, i) => `<tr><td>${i + 1}</td><td><a href="#/token/${t.addr}">${esc(t.name)}</a> <span class="muted">$${esc(t.symbol)}</span></td><td><span class="badge">Pays forward ${pct(t.curve.forwardShareBps)}</span></td><td>${fmtEth(t.curve.forwardedEth)}</td></tr>`
    )
    .join("")}</tbody></table>`;
}

async function tokenSummary(addr) {
  const t = token(addr);
  const [name, symbol, curve] = await Promise.all([t.name(), t.symbol(), launchpad().curveOf(addr)]);
  return { addr, name, symbol, curve };
}

function progressOf(curve) {
  return Number((curve.tokensSold * 10000n) / ethers.parseUnits("800000000", 18)) / 100;
}

function tokenCard(s) {
  const p = progressOf(s.curve);
  const badges = [
    s.curve.migrated ? `<span class="badge grad">Graduated</span>` : s.curve.complete ? `<span class="badge grad">Sold out</span>` : "",
    s.curve.forwardShareBps > 0 ? `<span class="badge">Pays forward ${pct(s.curve.forwardShareBps)}</span>` : "",
  ].join("");
  return `<a class="token-card" href="#/token/${s.addr}">
    <div><div class="name">${esc(s.name)}</div><div class="sym">$${esc(s.symbol)} · ${short(s.addr)}</div></div>
    <div>${badges}</div>
    <div class="progress" title="${p}% of curve sold"><span style="width:${p}%"></span></div>
    <div class="row"><span>${p.toFixed(1)}% to graduation</span><span>${fmtEth(s.curve.volumeEth, 2)} vol</span></div>
  </a>`;
}

async function renderTokens(append = false) {
  const list = $("#token-list");
  const more = $("#more");
  if (!deployed) {
    list.innerHTML = `<p class="empty" style="grid-column:1/-1">No tokens yet. The launchpad isn't deployed on ${esc(net.name)}.</p>`;
    more.hidden = true;
    return;
  }
  if (!append) {
    listOffset = 0;
    list.innerHTML = `<p class="muted">Loading…</p>`;
  }
  const lp = launchpad();
  const [addrs, total] = await Promise.all([lp.tokensPage(listOffset, PAGE), lp.tokenCount()]);
  const cards = await Promise.all(addrs.map((a) => tokenSummary(a).then(tokenCard).catch(() => "")));
  if (!append) list.innerHTML = "";
  list.insertAdjacentHTML("beforeend", cards.join(""));
  if (!list.children.length) list.innerHTML = `<p class="empty" style="grid-column:1/-1">No tokens launched yet. <a href="#/launch">Be the first.</a></p>`;
  listOffset += addrs.length;
  more.hidden = BigInt(listOffset) >= total;
}

async function renderToken(addr) {
  const el = $("#token-detail");
  if (!deployed || !ethers.isAddress(addr)) {
    el.innerHTML = `<p class="empty">Token not found.</p>`;
    return;
  }
  el.innerHTML = `<p class="muted">Loading…</p>`;
  let s;
  try {
    s = await tokenSummary(addr);
  } catch {
    el.innerHTML = `<p class="empty">That address isn't a Pay Forward token.</p>`;
    return;
  }
  const c = s.curve;
  const lp = launchpad();
  const [price, uri, bal] = await Promise.all([lp.priceOf(addr), token(addr).metadataURI(), account ? token(addr).balanceOf(account) : 0n]);
  const p = progressOf(c);
  const open = !c.complete;
  const safeUri = /^(https?:|ipfs:)/.test(uri) ? uri : "";

  el.innerHTML = `
    <h1>${esc(s.name)} <span class="muted">$${esc(s.symbol)}</span></h1>
    <div class="detail">
      <div class="card">
        <div class="progress" style="margin-bottom:8px"><span style="width:${p}%"></span></div>
        <div class="row" style="margin-bottom:16px"><span>${p.toFixed(2)}% of the curve sold</span><span>${c.migrated ? "Liquidity on DEX" : c.complete ? "Waiting to graduate" : "Trading on the curve"}</span></div>
        <dl class="kv">
          <dt>Market cap</dt><dd>${fmtEth(price * 1_000_000_000n, 2)}</dd>
          <dt>Price</dt><dd>${fmtEth(price * 1_000_000n, 6)} per 1M tokens</dd>
          <dt>ETH in curve</dt><dd>${fmtEth(c.realEth)}</dd>
          <dt>Volume</dt><dd>${fmtEth(c.volumeEth)}</dd>
          <dt>Fees</dt><dd>0.30% protocol + ${pct(c.creatorFeeBps)} creator</dd>
          <dt>Paid forward</dt><dd>${pct(c.forwardShareBps)} of creator fee · ${fmtEth(c.forwardedEth)} so far</dd>
          <dt>Creator</dt><dd>${addrLink(c.creator)}</dd>
          <dt>Contract</dt><dd>${addrLink(addr)}</dd>
          ${safeUri ? `<dt>Info</dt><dd><a href="${esc(safeUri)}" target="_blank" rel="noopener nofollow">${esc(safeUri.slice(0, 40))}</a></dd>` : ""}
        </dl>
        ${c.complete && !c.migrated ? `<button class="btn" id="migrate" style="margin-top:16px">Move liquidity to DEX</button>` : ""}
      </div>
      <div class="card">
        ${open ? `
        <div class="tabs"><button data-side="buy" class="on">Buy</button><button data-side="sell">Sell</button></div>
        <form id="trade" class="form" style="max-width:none">
          <label><span id="amt-label">Amount (ETH)</span><input name="amount" type="number" min="0" step="any" placeholder="0.0" required></label>
          <label>Max slippage (%)<input name="slip" type="number" min="0.1" max="50" step="0.1" value="2"></label>
          <p class="status" id="quote">Enter an amount to see a quote.</p>
          <p class="fineprint">You hold ${fmtTokens(bal)} $${esc(s.symbol)}</p>
          <button class="btn" type="submit">Buy</button>
          <p class="status" id="trade-status"></p>
        </form>` : `<p class="muted">Curve trading is closed. ${c.migrated ? "Trade on the DEX." : "Anyone can move the liquidity to the DEX."}</p>`}
      </div>
    </div>`;

  $("#migrate")?.addEventListener("click", async () => {
    try {
      const tx = await launchpad(requireSigner()).migrate(addr);
      await tx.wait();
      renderToken(addr);
    } catch (e) {
      alert(errText(e));
    }
  });

  if (!open) return;
  let side = "buy";
  const form = $("#trade");
  const quoteEl = $("#quote");
  const statusEl = $("#trade-status");
  el.querySelectorAll(".tabs button").forEach((b) =>
    b.addEventListener("click", () => {
      side = b.dataset.side;
      el.querySelectorAll(".tabs button").forEach((x) => x.classList.toggle("on", x === b));
      $("#amt-label").textContent = side === "buy" ? "Amount (ETH)" : `Amount ($${s.symbol})`;
      form.querySelector("button[type=submit]").textContent = side === "buy" ? "Buy" : "Sell";
      updateQuote();
    })
  );

  async function quote() {
    const raw = form.amount.value;
    if (!raw || Number(raw) <= 0) return null;
    const amount = ethers.parseUnits(raw, 18);
    if (side === "buy") {
      const [out, used] = await lp.quoteBuy(addr, amount);
      return { amount, out, used };
    }
    return { amount, out: await lp.quoteSell(addr, amount) };
  }
  async function updateQuote() {
    try {
      const q = await quote();
      if (!q) return (quoteEl.textContent = "Enter an amount to see a quote.");
      quoteEl.textContent = side === "buy"
        ? `≈ ${fmtTokens(q.out)} $${s.symbol}${q.used < q.amount ? ` (sells out the curve; uses ${fmtEth(q.used)}, rest refunded)` : ""}`
        : `≈ ${fmtEth(q.out, 6)} after fees`;
    } catch {
      quoteEl.textContent = "Couldn't get a quote.";
    }
  }
  form.amount.addEventListener("input", updateQuote);

  form.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    statusEl.className = "status";
    try {
      const w = requireSigner();
      const q = await quote();
      if (!q || q.out === 0n) throw new Error("Amount too small.");
      const slipBps = BigInt(Math.round(Number(form.slip.value) * 100));
      const minOut = (q.out * (10000n - slipBps)) / 10000n;
      statusEl.textContent = "Confirm in your wallet…";
      let tx;
      if (side === "buy") {
        tx = await launchpad(w).buy(addr, minOut, { value: q.amount });
      } else {
        const t = token(addr, w);
        if ((await t.allowance(account, net.contracts.launchpad)) < q.amount) {
          statusEl.textContent = "Approve the sale in your wallet…";
          await (await t.approve(net.contracts.launchpad, q.amount)).wait();
        }
        tx = await launchpad(w).sell(addr, q.amount, minOut);
      }
      statusEl.textContent = "Waiting for confirmation…";
      await tx.wait();
      statusEl.className = "status ok";
      statusEl.textContent = "Done.";
      setTimeout(() => renderToken(addr), 800);
    } catch (e) {
      statusEl.className = "status err";
      statusEl.textContent = errText(e);
    }
  });
}

async function renderCreator() {
  const card = $("#creator-card");
  if (!account) {
    card.innerHTML = `<p class="muted">Connect your wallet to see fees owed to you.</p>`;
    return;
  }
  if (!deployed) {
    card.innerHTML = `<p class="muted">The launchpad isn't deployed yet.</p>`;
    return;
  }
  const owed = await launchpad().creatorFeesPending(account);
  card.innerHTML = `
    <dl class="kv"><dt>Fees ready to claim</dt><dd>${fmtEth(owed, 6)}</dd></dl>
    <p class="fineprint">Creator fees from all your tokens collect here. Claim them whenever you like.</p>
    <button class="btn" id="claim" ${owed === 0n ? "disabled" : ""} style="margin-top:12px">Claim</button>
    <p class="status" id="claim-status"></p>`;
  $("#claim").addEventListener("click", async () => {
    const st = $("#claim-status");
    try {
      const tx = await launchpad(requireSigner()).claimCreatorFees();
      st.textContent = "Waiting for confirmation…";
      await tx.wait();
      renderCreator();
    } catch (e) {
      st.className = "status err";
      st.textContent = errText(e);
    }
  });
}

// ------------------------------------------------------------------ launch form

function wireLaunchForm() {
  const form = $("#launch-form");
  const feeOut = $("#fee-out");
  const shareOut = $("#share-out");
  form.fee.addEventListener("input", () => (feeOut.textContent = pct(form.fee.value)));
  form.share.addEventListener("input", () => (shareOut.textContent = `${form.share.value}%`));

  form.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    const st = $("#launch-status");
    st.className = "status";
    try {
      if (!deployed) throw new Error(`The launchpad isn't deployed on ${net.name} yet.`);
      const w = requireSigner();
      const firstBuy = form.firstBuy.value ? ethers.parseEther(form.firstBuy.value) : 0n;
      // The first buy happens in the same transaction that creates the token, so nobody can trade before it.
      const minOut = 0n;
      st.textContent = "Confirm in your wallet…";
      const lp = launchpad(w);
      const tx = await lp.launch(
        form.name.value.trim(),
        form.symbol.value.trim().toUpperCase(),
        form.uri.value.trim(),
        Number(form.fee.value),
        Number(form.share.value) * 100,
        minOut,
        { value: firstBuy }
      );
      st.textContent = "Launching…";
      const receipt = await tx.wait();
      const ev2 = receipt.logs.map((l) => { try { return lp.interface.parseLog(l); } catch { return null; } }).find((x) => x?.name === "TokenLaunched");
      st.className = "status ok";
      st.textContent = "Launched.";
      if (ev2) location.hash = `#/token/${ev2.args.token}`;
    } catch (e) {
      st.className = "status err";
      st.textContent = errText(e);
    }
  });
}

// ------------------------------------------------------------------ boot

$("#connect").addEventListener("click", () => connect().catch((e) => setStatusBanner(errText(e))));
$("#more").addEventListener("click", () => renderTokens(true));
wireLaunchForm();
window.addEventListener("hashchange", route);
if (!deployed) setStatusBanner(`Preview: the contracts aren't deployed on ${net.name} yet, so live numbers are empty.`);
route();
