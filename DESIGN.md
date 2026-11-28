# Liquidation Guardian — DESIGN

Track 1, Reactive Omni Buildathon. Deadline 2026-12-06 03:00 WIB.
Phase 1 (this document): research + contracts + local tests.
Phase 1 fix pass (2026-11-28): pre-flight audit blockers fixed — pay() /
coverDebt() added to both contracts, callback proxy corrected to the
current Omni proxy, Rescued-event dedup clearing, zero-address checks.
See §9. Tests re-run: 35 total, all passing (see §7).
Phase 2 — LIVE (2026-11-28): deployed on testnet and the full loop ran —
Monitor 0xd5270fe92aba82df7f5265dc2a98b5768cbefc2d, ReactiveGuardian
0xc01cb9a332fe27ec970964ab7d3cf884f6e517dd, Rescuer
0x365fc9c148a1ec6a9227dc63377d2f1f01abfa41. HF 1.1752 → 1.3500 in 2 s,
repaid 7.781595 USDC. Full record: PHASE2-RUN-RECORD.md.

## 1. Idea in one paragraph

A real Aave V3 position on Base Sepolia (WETH collateral, USDC debt) is
protected by a Reactive contract on Lasna. A small on-chain Monitor reads
the position's health factor and emits `HealthDropped` when it falls below
1.20. The Reactive contract subscribes to that event; on arrival it
requests a callback to a Rescuer contract on Base Sepolia, which repays
just enough USDC to bring the health factor back to ~1.35. The whole loop
is on-chain and produces the tx hashes the submission requires:
origin event → Lasna react → callback rescue.

## 2. Why this shape (the two traps, and the answers)

**Trap 1 — Aave emits no "health factor dropped" event, and a Reactive
contract cannot cheaply read Aave state on the destination chain.**
Answer: `Monitor.sol` on Base Sepolia. It is a dumb, auditable reader:
`checkHealth(user)` calls `Pool.getUserAccountData(user)` and emits
`HealthDropped(user, healthFactor, collateralBase, debtBase, timestamp)`
iff HF < 1.20. Anyone may call it; in the demo the operator calls it after
pushing the position down. The Reactive contract subscribes to exactly
this event from exactly this contract on chain 84532.

**Trap 2 — the testnet oracle price does not move.**
The Base Sepolia oracle actually reads WETH at **$1,659.24** (verified
2026-11-28, 8dp), not the $4,000 quoted in an Ethereum-Sepolia tutorial
— that figure belongs to a different testnet. Either way the price is
effectively static for a demo, so the HF drop is produced deliberately:
borrow more USDC against the same WETH collateral. The rescue amount is
computed on-chain from live Aave data, so it stays correct even if the
price does move.

**CRON was considered and rejected as the primary trigger.** Reactive's
CRON ticks (legacy system contract) would work, but an explicit event
from a named Monitor contract is easier for judges to follow and to
verify in a block explorer. CRON remains the fallback if the Monitor
event path has issues on Lasna.

## 3. Contracts

### Monitor — Base Sepolia
- `POOL` immutable (Aave Pool).
- `THRESHOLD = 1.20 ether` (HF is 1e18-scaled; no-debt returns max uint).
- `healthFactorOf(user)` view; `checkHealth(user)` emits `HealthDropped`
  iff HF < threshold. No dedup here — dedup lives in the Guardian, where
  the decision is made.

### ReactiveGuardian — Lasna
- Hand-written `ISystemContract` / `IReactive` (see §6 for why).
- `SYSTEM = 0x8888888888888888888888888888888888888888`.
- Constructor subscribes to `(84532, Monitor, HEALTH_DROPPED_TOPIC, IGNORE, IGNORE, IGNORE)`.
  `HEALTH_DROPPED_TOPIC = keccak256("HealthDropped(address,uint256,uint256,uint256,uint256)") = 0xa261d77241d2b9846d8e4446ac0696f93bad1c0baaf217d03a2bd3845ffbd075`.
- `react(LogRecord)` — guarded by `onlySystem`, never reverts on a
  non-matching log (docs: a revert still bills gas). Two routes:
  (1) a `Rescued` event from the Rescuer (opCode 2, user = topic1)
  clears `lastAlertHf[user]` so a demo re-run works without a manual
  reset; (2) a `HealthDropped` from the Monitor (opCode 3, user =
  topic1, HF = topic2). Skips HF >= 1.20, missing rescuer, and
  exact-duplicate alerts (`lastAlertHf[user]`). Otherwise requests a
  callback: `requestCallbackV_1_0({chainId: 84532, recipient: rescuer, gasLimit: 1_000_000, payload: rescue(address(0), user)})`.
  The first payload arg is a placeholder the network overwrites with this
  contract's address.
- `setRescuer(address)` owner-only — the Rescuer needs this contract's
  address at construction, so the cycle breaks here (per the docs'
  deployment order). It also subscribes to the Rescuer's `Rescued`
  events (`RESCUED_TOPIC = keccak256("Rescued(address,uint256,uint256,uint256,bool)") =
  0xc9155810c8768647ec5a7798d34aa556776b5e71d66008911f4dc887afe38c8f`);
  re-setting unsubscribes the previous Rescuer first. `resetAlert(user)`
  owner-only remains as the manual fallback.
- Payable constructor + `receive()` — funded with lREACT for reactive txs.
  Funding: PRIMARY route is `SYSTEM.depositTo(address(this))` (credits
  reserves, settles debt first); a direct balance is only the fallback.
- `pay(uint256)` — only the system contract may call it; hands `amount_`
  to the caller. The system calls it when a fee is charged and reserves
  are empty. `coverDebt()` — owner-only; reads `SYSTEM.debt(address(this))`
  and pays it. Both are minimal (plain transfer, AbstractPayer semantics
  from dev.reactive.network/economy) so a charge fits the 50,000-gas
  payment budget. Without them, funds in the contract strand in debt.
- Constructor requires non-zero `monitor_` and `owner_`.

### Rescuer — Base Sepolia
- Hand-written equivalent of `AbstractCallback` (current two-arg form):
  `CALLBACK_PROXY` + `REACTIVE` immutables; `rescue()` requires
  `msg.sender == CALLBACK_PROXY` AND injected address `== REACTIVE`.
  One check without the other is forgeable.
- `CALLBACK_PROXY` is the CURRENT Omni proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`
  (218 bytes; `_gasPriceCoeffPer1000`=1100, `_extraGas`=80000,
  `_maxChargeGas`=50000). The legacy proxy `0xa6eA49Ed…` (6,312 bytes)
  has fee getters that revert — do NOT use it (see §9).
- `pay(uint256)` — only the callback proxy may call it; hands `amount_`
  to the caller when a callback fee is charged and reserves are empty.
  `coverDebt()` — owner-only; reads `CALLBACK_PROXY.debt(address(this))`
  and pays it. Same AbstractPayer semantics and 50,000-gas budget as the
  Guardian. Funding: PRIMARY route is `CALLBACK_PROXY.depositTo(address(this))`;
  a direct ETH balance + `coverDebt()` is the fallback.
- `withdraw()` emits `Withdrawn` BEFORE the external transfers
  (checks-effects-interactions); amounts are already known, so behaviour
  is unchanged.
- Constructor requires all five addresses non-zero.
- `rescue(reactive, user)`:
  1. Reads `getUserAccountData(user)`; requires HF < 1.20.
  2. Computes the debt that leaves HF at exactly 1.35:
     `targetDebt = collateralBase * liqThreshold * 1e18 / (10_000 * 1.35e18)`.
  3. `repayToken = (debt - targetDebt) * 10^USDCdecimals / 10^8`
     (Aave base currency is USD, 8dp; USDC is 6dp).
  4. If the reserve is short, repays everything held (partial rescue,
     flagged in the event) instead of reverting — a failed callback still
     bills gas.
  5. `POOL.repay(USDC, repayToken, 2, user)` (variable rate), reads HF
     after, emits `Rescued(user, hfBefore, hfAfter, repaid, wasPartial)`.
- Payable constructor + `receive()` — holds ETH for callback billing.
  USDC reserve is funded by plain transfer. Owner-only `withdraw()`
  recovers leftovers after the demo.

## 4. Verified addresses (checked on-chain 2026-11-28)

Method: `cast code` (has code?) + `cast call` against
`https://sepolia.base.org` / `https://sepolia.unichain.org` /
`https://lasna-rpc.rnk.dev` / `https://eth-sepolia.api.onfinality.io/public`,
plus the 8 fork tests in `test/ForkAave.t.sol` which re-pin these on
every run. Sources: dev.reactive.network (Origins & Destinations,
Reactive Mainnet/Lasna, Callback Contracts, Reactive Contracts),
docs.pods.finance (Aave Base Sepolia), Aave address book via
PoolAddressesProvider.

| What | Address | How verified |
|---|---|---|
| Aave V3 Pool, Base Sepolia | `0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27` | `Provider.getPool()` returns it; `getReserveData(WETH)` returns live data |
| PoolAddressesProvider | `0xE4C23309117Aa30342BFaae6c95c6478e0A4Ad00` | `getPool()` → Pool; `getPoolDataProvider()` → `0xBc9f…`; `getPriceOracle()` → `0x943b…` |
| PoolDataProvider | `0xBc9f5b7E248451CdD7cA54e717a2BFe1F32b566b` | Registry return; `getReserveTokensAddresses(WETH)` → aWETH `0x73a5…`; `(USDC)` → aUSDC `0x10F1…` |
| Aave test USDC (6dp) | `0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f` | `symbol()` = "USDC", `decimals()` = 6 |
| aBasSepUSDC | `0x10F1A9D11CDf50041f3f8cB7191CBE2f31750ACC` | DataProvider token map |
| aWETH | `0x73a5bB60b0B0fc35710DDc0ea9c407031E31Bdbb` | DataProvider token map |
| WETH, Base Sepolia | `0x4200000000000000000000000000000000000006` | Canonical; reserve config LTV 8350 / LT 8500 / active / not frozen |
| WETH Gateway | `0x0568130e794429D2eEBC4dafE18f25Ff1a1ed8b6` | Has code; documented in Aave Base Sepolia references |
| Price oracle | `0x943b0dE18d4abf4eF02A85912F8fc07684C141dF` | `getAssetPrice(WETH)` = 165924362662 ($1,659.24 @8dp); USDC ≈ $0.9999 |
| Reactive system contract | `0x8888888888888888888888888888888888888888` | dev.reactive.network (current Omni docs); `debt()`/`reserves()` return 0 for an unfunded address (verified 2026-11-28) |
| Callback proxy, Base Sepolia (CURRENT) | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` | 218 bytes; `_gasPriceCoeffPer1000`=1100, `_extraGas`=80000, `_maxChargeGas`=50000; `debt()`/`reserves()` exist and return 0 (verified 2026-11-28) |
| Callback proxy, Base Sepolia (LEGACY — DO NOT USE) | `0xa6eA49Ed671B8a4dfCDd34E36b7a75Ac79B8A5a6` | 6,312 bytes (not 12,627 as first noted); all three fee getters revert |
| Callback proxy, Unichain Sepolia (CURRENT) | `0x775c9B990ADe401060B78D0e98684eEf8d2466C1` | 218 bytes; fee getters 1100 / 80000 / 50000 (verified 2026-11-28) |
| Callback proxy, Unichain Sepolia (LEGACY — DO NOT USE) | `0x9299472A6399Fd1027ebF067571Eb3e3D7837FC4` | Superseded by `0x775c…` above |
| Lasna RPC | `https://lasna-rpc.rnk.dev/` | Docs; chain 5318007, currency lREACT |
| Lasna faucet (Base Sepolia) | `0x2afaFD298b23b62760711756088F75B7409f5967` | Has code; docs: send Base Sepolia ETH, 1 ETH → 100 lREACT, max 5 ETH/tx |
| Lasna faucet (Eth Sepolia) | `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434` | Has code; same rate |
| Tzer0 wallet (deployer/user) | `0x2d3162d14163E779B444D3362F73Aa22561e0fa0` | User decision 2026-11-28; balances re-verified §5 |

### CORRECTION — DataProvider address in the original briefing was wrong
The briefing listed `0x3cB7B00B6C09B71998124196691e8bF2694De863` as the
DataProvider. On Base Sepolia that address's `getAllReservesTokens()`
**reverts**, and the provider registry says the DataProvider is
`0xBc9f5b7E248451CdD7cA54e717a2BFe1F32b566b`. The contracts and all docs
here use `0xBc9f…`. (`0x3cB7…` may belong to another chain/deployment;
it is not the Base Sepolia DataProvider.)

### Also corrected / disproven during verification
- A second "Pool" address circulating in third-party docs,
  `0x07eA79F68B2B3df564D0A34F8e19D9B1e339814b`, is **not** the Pool for
  this deployment: the provider registry returns `0x8bAB…`, and
  `getReserveData` works on `0x8bAB…`.
- The "$4,000 WETH" oracle figure belongs to **Ethereum Sepolia**, not
  Base Sepolia. Base Sepolia read **$1,659.24** at the first check,
  **$1,662.61** at the pre-flight check, and **$1,665.12** at the fix-pass
  check (2026-11-28) — the price drifts slowly. All demo math in §5 uses
  the latest read, and the deployment plan makes a live recompute
  MANDATORY before the trigger borrow (§9, DEPLOYMENT_PLAN §3).
- **Anomaly (not a blocker):** `Pool.getAddressesProvider()` reverts via
  cast on BOTH Pool candidates, although `getReserveData` and
  `getUserAccountData` work fine on `0x8bAB…` and the provider registry
  points at it. Cause unknown; the registry is authoritative here.
  Re-check at deploy time; if it still reverts, note it in the submission
  record and move on.

## 5. Demo math (live values, 2026-11-28)

Oracle: WETH $1,662.61 at the last pre-flight check (USDC $0.9999).
WETH LT 85%, LTV 83.5%. The price drifts ($1,659.24 → $1,662.61 →
$1,665.12 across the day), so the deployment plan makes a live
recompute MANDATORY: read the oracle fresh, then size the trigger
borrow to land HF ~1.17–1.18. The numbers below are the plan at
$1,662.61, not hardcoded values — the Rescuer computes the repay
on-chain from live Aave data.

| Step | Position | HF |
|---|---|---|
| Supply 0.05 WETH ($83.13 collateral) | coll $83.13, debt $0 | ∞ |
| Borrow 50 USDC | debt $50.00 | 70.66 / 50.00 = **1.41** |
| Borrow +10 USDC (trigger) | debt $60.00 | 70.66 / 60.00 = **1.178** (< 1.20 ✓) |
| Rescue repays ~7.65 USDC | debt ~$52.34 | 70.66 / 52.34 = **1.35** ✓ |

Rescuer reserve: **10 test USDC** (covers the ~7.65 repay + margin).
Local tests prove the same math at the $1,659.24 mock price: HF 1.175
→ 1.35, repaid exactly 7,764,552 (6dp) USDC.

## 6. Why no reactive-lib import (execution-risk flag + version)

During Phase 1, `forge install Reactive-Network/reactive-lib` /
`reactive-test-lib` triggered an **execution-risk check**. Per that
check, the library content was not built, tested, imported, loaded, or
sourced. The directories exist on disk (`lib/reactive-lib`,
`lib/reactive-test-lib`) but **no contract or test imports them**.

Instead, `src/interfaces/` hand-defines the exact API surface used,
copied from the current public docs (dev.reactive.network):
`subscribe/unsubscribe/requestCallback(V_1_0)`, `LogRecord`,
`SYSTEM = 0x8888…`, `REACTIVE_IGNORE`, callback payload rules, plus
— since the fix pass — the fee-accounting surface from the Economy
page: `debt(address)`, `reserves(address)`, `depositTo(address)`, and
the `AbstractPayer` `pay(uint256)` / `coverDebt()` shapes (implemented
minimally in both contracts; see §3). The library's own docs page
(dev.reactive.network/legacy/reactive-library) was used only as a
*description* of those two functions, never as source to build from.
This is also technically the right call for a second reason: the
legacy test lib targets the retired ReactVM model (system contract
`0xfffFfF`, `vmOnly`, `emit Callback`), while current Omni uses the
`0x8888…` system contract and `requestCallbackV_1_0()` — the legacy
mocks would test the wrong protocol. Our mocks (`test/mocks/`) model
the Omni API, including fee charging since the fix pass.

**Before switching the contracts to import the official library, the
user must explicitly approve processing that library.** Switching is
a small diff (replace the hand-written interfaces with the lib imports
and re-run the same tests), and should be done before deployment
if approved — the judges' reference implementations use the lib.

## 7. Test results (2026-11-28, re-run after the fix pass)

- `forge build` — compiles, solc 0.8.29, linter warnings only.
- Local suite `LiquidationGuardianTest` — **26/26 pass**: everything
  Phase 1 proved (topic constants, subscription registration, monitor
  silent above / emits below threshold, rescue math HF 1.175 → ~1.35
  repaid 7.764552 USDC, partial rescue on short reserve, direct-call
  and wrong-reactive rejections, full cycle Monitor → react → callback
  → rescue, duplicate-alert dedup, above-threshold / wrong-chain /
  wrong-contract logs ignored, non-system `react()` reverts,
  supply+borrow flow mirrors the demo) PLUS the fix-pass tests:
  `pay()` settles a charge via the system/proxy, `coverDebt()` settles
  a stranded charge after a direct transfer, `depositTo()` settles debt
  first then builds reserves, charges consume reserves before debt
  accrues, a charge after the callback settles, a `Rescued` event
  clears the dedup state so a same-HF re-run triggers a second
  callback, and zero-address validation on all three constructors.
- Fork suite `ForkAaveTest` (`--fork-url https://sepolia.base.org`) —
  **8/8 pass, 1 skipped**: provider→Pool, provider→DataProvider,
  token maps, oracle prices sane, WETH reserve config, empty user
  account data (Tzer0 wallet, HF = max uint), callback proxy FEE MODEL
  (codesize 218, fee getters 1100 / 80000 / 50000, `debt()`/`reserves()`
  exist), Monitor reads live Aave. The 9th test (Unichain proxy fee
  model) SKIPS on a Base fork by design — forge cannot switch a Base
  fork to an OP-stack fork mid-run; it passes on its own Unichain-fork
  run (`forge test --fork-url https://sepolia.unichain.org
  --match-test testFork_UnichainProxyFeeModel`), verified 2026-11-28.
- **Total: 34 passed, 0 failed, 1 skipped (Base-fork run).**
- Local deploy rehearsal (`script/DeployLocal.s.sol`, anvil simulation)
  — exits 0, now also funding both contracts via `depositTo()` reserves
  (Guardian 0.05 ether, Rescuer 0.005 ether in the rehearsal).
  Phase 1 measured CREATE gas: Monitor 224,878; ReactiveGuardian
  741,847 (incl. subscribe); Rescuer 807,089; `setRescuer` 24,050 —
  measured BEFORE pay()/coverDebt()/Rescued-subscription were added, so
  treat them as estimates and record fresh numbers at live deploy.
- Two findings from the rehearsal, both recorded for Phase 2:
  (a) solc 0.8.29 **reverts high-level calls to an address with no
  code** — the Guardian can only deploy where the system contract
  exists (Lasna: yes). (b) In a forge script, `msg.sender` is not the
  deployer for owner-only calls made by the script contract; the live
  deploy script must call `setRescuer` from the owner wallet itself.

## 8. Known limitations (Phase 1 scope)

- One position, one threshold, one rescue action. No multi-user, no
  collateral-top-up path (repay-only rescue), no CRON fallback wired
  (documented as fallback only).
- Guardian dedup skips exact-duplicate HF alerts; a `Rescued` event
  clears it automatically, and `resetAlert(user)` (owner) remains as
  the manual fallback.
- Rescuer repays from its own USDC reserve; if the reserve is empty it
  reverts (`ReserveEmpty`) and the callback still bills gas.
- `Pool.getAddressesProvider()` anomaly (§4) is unexplained but not
  blocking.
- Live lREACT costs (react tx + callback request) are not yet measured;
  Lasna gas price was 100 gwei at the fix-pass check (2026-11-28), so
  the 10 lREACT funding in the plan covers the ~742k-gas Guardian
  deploy (~0.074 lREACT) many times over. Top up if the first react
  shows a higher real cost.

## 9. Pre-flight audit fix pass (2026-11-28)

Two blockers, both confirmed against the official docs and on-chain
before fixing; no transactions, no deployments, no signing.

**Blocker 1 — pay()/coverDebt() missing (dev.reactive.network/economy).**
The system contract / callback proxy call `pay()` on the contract when
a fee is charged and reserves are empty; a balance sitting in the
contract settles nothing on its own, and funds in a contract with no
`pay()` strand in debt. Both contracts had `receive()` + a payable
constructor but no `pay()`. Fixed in `ReactiveGuardian.sol` and
`Rescuer.sol`: `pay(uint256)` guarded by the service provider
(SYSTEM / CALLBACK_PROXY), plain transfer to the caller;
`coverDebt()` owner-only, reads `debt(address(this))` from the
provider and pays it; both minimal for the 50,000-gas payment budget.
Funding route changed to `depositTo()` reserves as PRIMARY, direct
balance + `pay()` as fallback. Mocks now simulate charging
(`charge()` consumes reserves, then calls `pay()`; a reverting `pay()`
leaves the debt standing), and the tests assert debt settles via
`pay()` instead of stranding — including the mock-accounting subtlety
that the payment itself clears the debt (the provider credits it on
receipt), which the first mock version missed and the tests caught.

**Blocker 2 — wrong callback proxy (dev.reactive.network/origins-and-destinations).**
The code used `0xa6eA49Ed…` (legacy proxy: 6,312 bytes, fee getters
revert). The current Omni proxy on Base Sepolia is
`0x476F44b11F5C942c58f4c8E3d0300E5710743585` (218 bytes,
`_gasPriceCoeffPer1000`=1100, `_extraGas`=80000, `_maxChargeGas`=50000);
Unichain Sepolia's current proxy is `0x775c9B990ADe401060B78D0e98684eEf8d2466C1`
(same fee model). All verified on-chain via `cast` before fixing.
`Rescuer` now takes the new proxy as its constructor argument; the
docs tables, fork tests (fee-model assertions, not just code presence),
and deployment plan use it. Also fixed the "12,627 bytes" nit — the
legacy proxy's real codesize is 6,312 bytes.

**Should-fixes applied in the same pass:**
3. Dedup now clears on a `Rescued` event (Guardian subscribes to the
   Rescuer in `setRescuer()`); `resetAlert()` stays as manual fallback.
4. Deployment plan gained pre-flight checks (subscription-active,
   `debt()`/`reserves()` on both sides, `depositTo()` funding steps,
   same-day proxy-address confirmation) — see DEPLOYMENT_PLAN §0.
5. Trigger borrow is price-sensitive: the live-price recompute is now
   MANDATORY in the plan, with an explicit HF < 1.20 pre-check before
   `checkHealth()`.
6. Zero-address `require()`s in all three constructors (and
   `setRescuer()`).
7. `Rescuer.withdraw()` now emits `Withdrawn` before the external
   calls; behaviour unchanged.
