# Liquidation Guardian — DEPLOYMENT PLAN (Phase 2, NOT executed)

> Nothing in this file has been run. No transaction has been broadcast.
> Execute only with the user's explicit go-ahead for Phase 2, and only
> with the Tzer0 testnet wallet on testnets. Never mainnet, never the
> main BAW wallet.

## 0. Pre-conditions (verify fresh on the day)

- Balances (2026-11-28 ~06:55 WIB): Base Sepolia 0.391386 ETH, Sepolia
  0.649482 ETH, Unichain 0, Lasna 0, test USDC 0, WETH 0.
  Re-check before starting; keep ≥ 0.10 ETH Base Sepolia spare for the
  Tzer0/Nilly daily runs — Guardian funds are segregated in the Rescuer,
  but the deployer's gas comes from the shared wallet.
- Live oracle: `cast call 0x943b0dE18d4abf4eF02A85912F8fc07684C141dF
  "getAssetPrice(address)(uint256)" 0x4200000000000000000000000000000000000006
  --rpc-url https://sepolia.base.org` — recompute the demo amounts in §3
  from the live price (plan below uses $1,662.61). **MANDATORY: do not
  reuse a stale price — the trigger borrow is price-sensitive (see §3).**
- Live gas prices: `cast gas-price --rpc-url https://sepolia.base.org`
  and `--rpc-url https://lasna-rpc.rnk.dev/` (Lasna was 100 gwei at the
  fix-pass check, 2026-11-28).

### Pre-flight checks (do these BEFORE any deployment)

```bash
RPC_B=https://sepolia.base.org
RPC_L=https://lasna-rpc.rnk.dev/
SYSTEM=0x8888888888888888888888888888888888888888
PROXY=0x476F44b11F5C942c58f4c8E3d0300E5710743585
USER=0x2d3162d14163E779B444D3362F73Aa22561e0fa0

# 1. Same-day proxy confirmation: the CURRENT Omni proxy is 218 bytes
#    with fee getters 1100 / 80000 / 50000. If any of these differ, STOP
#    — the proxy address changed again; re-check the Origins &
#    Destinations docs page before proceeding.
cast code $PROXY --rpc-url $RPC_B | wc -c   # expect 439 chars == 218 bytes
cast call $PROXY "_gasPriceCoeffPer1000()(uint256)" --rpc-url $RPC_B  # expect 1100
cast call $PROXY "_extraGas()(uint256)" --rpc-url $RPC_B              # expect 80000
cast call $PROXY "_maxChargeGas()(uint256)" --rpc-url $RPC_B          # expect 50000

# 2. System contract accounting exists on Lasna (debt/reserves must
#    answer, not revert).
cast call $SYSTEM "debt(address)(uint256)" $USER --rpc-url $RPC_L    # expect 0
cast call $SYSTEM "reserves(address)(uint256)" $USER --rpc-url $RPC_L # expect 0

# 3. Proxy accounting exists on Base Sepolia.
cast call $PROXY "debt(address)(uint256)" $USER --rpc-url $RPC_B     # expect 0
cast call $PROXY "reserves(address)(uint256)" $USER --rpc-url $RPC_B  # expect 0

# 4. Subscription check (AFTER Guardian deploy, BEFORE the demo):
#    Reactscan subscription list, or the MCP list_subscriptions tool —
#    the Guardian must show an ACTIVE subscription to
#    (84532, Monitor, HealthDropped topic 0xa261d77241d2b9846d8e4446ac0696f93bad1c0baaf217d03a2bd3845ffbd075)
#    AND to (84532, Rescuer, Rescued topic 0xc9155810c8768647ec5a7798d34aa556776b5e71d66008911f4dc887afe38c8f).
#    No active subscription == no react tx == no score. Do not demo until both show active.

# 5. Funding state after §1/§2 (debt 0, reserves > 0 on both sides):
cast call $SYSTEM "debt(address)(uint256)" <GUARDIAN> --rpc-url $RPC_L
cast call $SYSTEM "reserves(address)(uint256)" <GUARDIAN> --rpc-url $RPC_L
cast call $PROXY "debt(address)(uint256)" <RESCUER> --rpc-url $RPC_B
cast call $PROXY "reserves(address)(uint256)" <RESCUER> --rpc-url $RPC_B
```

## 1. Faucets (all testnet, all free, no real money)

| Need | How | Amount |
|---|---|---|
| lREACT (Lasna gas + Guardian funding) | Send Sepolia ETH to `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434` (Eth Sepolia) **or** Base Sepolia ETH to `0x2afaFD298b23b62760711756088F75B7409f5967`; 1 ETH → 100 lREACT, max 5 ETH/tx. Or call `request(address)` with value. | **0.1 ETH → 10 lREACT** (deployer + Guardian funding; generously more than needed) |
| Base Sepolia ETH | Already held (0.391 ETH). If low: Alchemy / Chainlink / CDP Base Sepolia faucet, or bridge Sepolia ETH. | — |
| Unichain Sepolia ETH | **Not needed** — no Unichain component in this design. | 0 |
| Aave test USDC (Rescuer reserve) | https://staging.aave.com/faucet — mint() is owner-restricted, direct mint does NOT work. | **10 USDC** (claim until ≥ 10 held; faucet amount per claim TBD at deploy time) |
| WETH | No faucet — supplied via WETH Gateway with native ETH (§3). | 0.05 ETH worth |

### Funding route (PRIMARY vs fallback)

- **PRIMARY — `depositTo()` reserves.** After deploying the Guardian,
  fund it with `cast send $SYSTEM "depositTo(address)" $GUARDIAN
  --value 10ether --rpc-url $RPC_L` (value in lREACT). After deploying
  the Rescuer, fund it with `cast send $PROXY "depositTo(address)"
  $RESCUER --value 0.02ether --rpc-url $RPC_B` (value in Base Sepolia
  ETH). `depositTo()` settles any outstanding debt first, then adds the
  remainder to reserves; charges then consume reserves before any debt
  accrues. Verify with the `debt()`/`reserves()` queries in §0.
- **FALLBACK — direct balance + `pay()`/`coverDebt()`.** The contracts
  keep payable constructors + `receive()`, so they can also hold a
  direct balance. That balance settles NOTHING on its own: if debt
  accrues, call `coverDebt()` on the contract (owner) after funding it
  directly, or top up via `depositTo()`. Never assume a direct transfer
  cleared debt — always re-check `debt()` afterwards.

## 2. Deploy order (exact)

Deploy with the Tzer0 wallet `0x2d3162d14163E779B444D3362F73Aa22561e0fa0`
as owner everywhere.

| # | What | Chain | Constructor args | Funding at deploy |
|---|---|---|---|---|
| 1 | `Monitor` | Base Sepolia | Pool `0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27` | — |
| 2 | `ReactiveGuardian` | Lasna | Monitor addr (from #1), owner = Tzer0 wallet | Payable constructor may carry a small direct balance (fallback only); PRIMARY funding is step 2b |
| 2b | `SYSTEM.depositTo(Guardian)` | Lasna | — | **10 lREACT** to reserves (primary route; see §1) |
| 3 | `Rescuer` | Base Sepolia | Callback proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585` (**current Omni proxy — NOT the legacy `0xa6eA…`**), reactive = Guardian addr (from #2), Pool `0x8bAB…`, USDC `0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f`, owner = Tzer0 wallet | Payable constructor may carry a small direct balance (fallback only); PRIMARY funding is step 3b |
| 3b | `PROXY.depositTo(Rescuer)` | Base Sepolia | — | **0.02 Base Sepolia ETH** to reserves (primary route; see §1) |
| 4 | `Guardian.setRescuer(Rescuer)` | Lasna | — | Called **from the Tzer0 wallet itself** (owner-only; a script contract cannot call it — see DESIGN §7). This also subscribes the Guardian to the Rescuer's `Rescued` events, which clears the dedup state after a rescue. |
| 5 | Transfer 10 test USDC → Rescuer | Base Sepolia | — | — |
| 6 | Verify wiring (§4) + pre-flight §0 checks 4–5 | — | — | — |

## 3. Position + demo (amounts at WETH $1,662.61 — RECOMPUTE LIVE, mandatory)

**MANDATORY live recompute — do not skip.** The trigger borrow is
price-sensitive: the oracle drifted $1,659.24 → $1,662.61 → $1,665.12
across one day. Before step A, read the oracle fresh (§0) and compute:

```
collateral_usd = 0.05 * weth_price          # 0.05 WETH supplied
max_safe_debt = collateral_usd * 0.85 / 1.35 # debt that leaves HF 1.35
trigger_debt  = collateral_usd * 0.85 / 1.175 # debt that lands HF ~1.175
borrow_B       = 50 USDC (first borrow; HF must stay > 1.20 after it)
borrow_C       = trigger_debt - 50 USDC       # second borrow, sized to land HF 1.17–1.18
```
At $1,662.61: collateral $83.13, trigger debt $60.00, so borrow B = 50
USDC and borrow C = 10 USDC (HF ≈ 1.178). If the fresh price gives a
different trigger debt, adjust borrow C (not the 0.05 WETH supply) to
land HF in 1.17–1.18. The Rescuer computes the repay on-chain from live
Aave data, so only the trigger sizing needs this recompute.

| Step | Action | Expected result |
|---|---|---|
| A | WETH Gateway `depositETH(Pool, Tzer0, 0)` with **0.05 ETH** (gateway `0x0568130e794429D2eEBC4dafE18f25Ff1a1ed8b6`) | 0.05 aWETH, collateral ~$83.13, HF = max |
| B | Pool `borrow(USDC, 50 USDC, 2, 0, Tzer0)` | Debt $50.00, **HF ≈ 1.41** |
| B′ | **PRE-CHECK (mandatory):** read HF — must be > 1.20 after B. If it is not, the price moved: stop, recompute, do not proceed. | HF > 1.20 ✓ |
| C | Pool `borrow(USDC, <recomputed> USDC, 2, 0, Tzer0)` (≈ 10 USDC at $1,662.61) | Debt ≈ $60.00, **HF ≈ 1.178** (< 1.20 — trigger armed) |
| C′ | **PRE-CHECK (mandatory):** read HF — must be < 1.20 after C. If it is ≥ 1.20, the trigger did not arm: do NOT call `checkHealth()` (nothing would emit and the demo stalls). Borrow a little more and re-check. | HF < 1.20 ✓ |
| D | `Monitor.checkHealth(Tzer0)` | **`HealthDropped` event — tx hash #1 (origin event)** |
| E | Wait — Lasna picks up the event, `react()` runs | **Reactive tx — tx hash #2** (lasna.reactscan.net) |
| F | Callback delivered to Rescuer | **Callback tx — tx hash #3** (sepolia.basescan.org), `Rescued` event, repaid ≈ 7.65 USDC |
| G | Verify | **HF ≈ 1.35** (see §4) |

HF = collateral × 0.85 / debt; repay needed = debt − (collateral ×
0.85 / 1.35). The Rescuer computes this on-chain; only steps B/C
amounts need adjusting to land HF just below 1.20 after step C.

## 4. Gas estimates (measured vs estimated)

Measured in local simulation (forge script trace, 2026-11-28) BEFORE
pay()/coverDebt()/Rescued-subscription were added — treat CREATE gas
as estimates and record the fresh numbers at live deploy. CREATE gas
is chain-independent; only gas price varies. Live subscribe cost
inside the Guardian deploy may differ from the mock's by ±20%. Lasna
gas price was 100 gwei at the fix-pass check: the Guardian deploy
(~742k gas) costs ~0.074 lREACT, so 10 lREACT funding covers it many
times over.

| Step | Gas | Basis |
|---|---|---|
| Monitor deploy | 224,878 | measured |
| ReactiveGuardian deploy | 741,847 | measured (incl. subscribe) |
| Rescuer deploy | 807,089 | measured |
| `setRescuer` | 24,050 | measured |
| USDC transfer to Rescuer | ~50,000 | estimated |
| Gateway `depositETH` (supply) | ~200,000–250,000 | estimated |
| `borrow` × 2 | ~200,000 each | estimated |
| `checkHealth` | ~50,000 | estimated |
| Rescue callback (limit 1,000,000) | ~300,000–400,000 actual | estimated (test `rescue()` ≈ 192k + proxy overhead) |

Cost at 0.1 gwei: all Base Sepolia steps ≈ 0.0002 ETH total. At 1 gwei:
≈ 0.002 ETH. At 10 gwei: ≈ 0.02 ETH. Wallet holds 0.391 ETH — ample.
Lasna costs are in lREACT; 10 lREACT funding covers ~2M gas many times
over at any plausible Lasna gas price — verify with `cast gas-price`
first.

## 5. Verification queries (prove the full loop)

```bash
RPC_B=https://sepolia.base.org
RPC_L=https://lasna-rpc.rnk.dev/
POOL=0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27
SYSTEM=0x8888888888888888888888888888888888888888
PROXY=0x476F44b11F5C942c58f4c8E3d0300E5710743585
USER=0x2d3162d14163E779B444D3362F73Aa22561e0fa0
# HF before / after (6 values; 6th is HF, 1e18-scaled; max uint = no debt)
cast call $POOL "getUserAccountData(address)(uint256,uint256,uint256,uint256,uint256,uint256)" $USER --rpc-url $RPC_B
# Rescuer USDC reserve
cast call 0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f "balanceOf(address)(uint256)" <RESCUER> --rpc-url $RPC_B
# Guardian wiring
cast call <GUARDIAN> "rescuer()(address)" --rpc-url $RPC_L
cast call <GUARDIAN> "MONITOR()(address)" --rpc-url $RPC_L
# Funding state (debt must be 0, reserves > 0 on both sides)
cast call $SYSTEM "debt(address)(uint256)" <GUARDIAN> --rpc-url $RPC_L
cast call $SYSTEM "reserves(address)(uint256)" <GUARDIAN> --rpc-url $RPC_L
cast call $PROXY "debt(address)(uint256)" <RESCUER> --rpc-url $RPC_B
cast call $PROXY "reserves(address)(uint256)" <RESCUER> --rpc-url $RPC_B
# Dedup state (0 after a rescue lands; non-zero means a Rescue is pending)
cast call <GUARDIAN> "lastAlertHf(address)(uint256)" $USER --rpc-url $RPC_L
# Events (after the demo)
cast logs --from-block <D_BLOCK> --to-block latest --address <MONITOR> \
  "HealthDropped(address,uint256,uint256,uint256,uint256)" --rpc-url $RPC_B
cast logs --from-block <F_BLOCK> --to-block latest --address <RESCUER> \
  "Rescued(address,uint256,uint256,uint256,bool)" --rpc-url $RPC_B
```

Explorers: Base Sepolia https://sepolia.basescan.org, Lasna
https://lasna.reactscan.net/. The three hashes for the submission are
#1 `HealthDropped` (Base), #2 reactive tx (Lasna), #3 callback
(Base).

## 6. If something fails (docs checklist, dev.reactive.network/debugging)

- **No react tx:** subscription wrong (chain/contract/topic) — re-check
  Guardian constructor args and the §0 check 4 subscription list;
  `HealthDropped` topic must be
  `0xa261d77241d2b9846d8e4446ac0696f93bad1c0baaf217d03a2bd3845ffbd075`;
  Guardian in debt (lREACT) — check `SYSTEM.debt(Guardian)`; if > 0,
  settle with `SYSTEM.depositTo(Guardian)` (primary) or fund the
  Guardian directly + call `coverDebt()` (fallback). An indebted
  contract goes quiet rather than failing loudly — always check debt
  first.
- **Callback requested but not arriving:** gas limit < 100,000 (ours is
  1,000,000 — not this); recipient in debt (`InDebt` — check
  `PROXY.debt(Rescuer)`; settle with `PROXY.depositTo(Rescuer)` or fund
  + `coverDebt()` on the Rescuer); recipient has no code
  (`NotAContract` — wrong Rescuer address); `InsufficientGas` (raise
  gas limit — needs a Guardian change, redeploy); method reverted
  (`CallbackFailure` — read the revert: likely `HealthFactorNotLow` if
  HF recovered, or `ReserveEmpty`).
- **Rescue happened but the dedup state did not clear:** the Guardian's
  `Rescued` subscription (set in `setRescuer()`, §0 check 4) is missing
  or the rescue log was not delivered — use `resetAlert(user)` (owner)
  as the manual fallback before a re-run.
- **Rescue repays wrong amount:** re-read oracle price and recompute;
  check `liqThreshold` from `getUserAccountData` (expect 8500).
- **Faucet short:** staging.aave.com/faucet amount per claim is
  unverified — if < 10 USDC, claim again or shrink the demo (supply
  0.025 WETH / borrow 25+5 USDC / reserve 5 USDC scales linearly).

## 7. Submission checklist (DoraHacks, after a successful live loop)

- [ ] Public GitHub repo (push from `~/workspace/reactive-liquidation-guardian/` — user approval first; remove nothing, add no secrets)
- [ ] Deployed addresses: Monitor, ReactiveGuardian, Rescuer
- [ ] Tx hashes: #1 origin event, #2 Lasna react, #3 callback rescue
- [ ] Demo video < 3 minutes showing the loop + HF before/after
- [ ] README + DESIGN.md in the repo (already written)
- [ ] One project per team rule: this is a fresh build for Reactive only;
  DailyFest stays the Agent ID Hackathon submission — no conflict.
