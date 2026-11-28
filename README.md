# Liquidation Guardian — Reactive Omni Buildathon, Track 1

**Status: LIVE ON TESTNET — full loop verified 2026-11-28. HF 1.1752 → 1.3500
in 2 seconds. Not submitted to DoraHacks yet (repo + demo video are the
remaining steps).**

A real Aave V3 position on Base Sepolia is watched by an on-chain Monitor.
When its health factor drops below 1.20, a Reactive contract on Lasna
reacts and callbacks a Rescuer on Base Sepolia, which repays enough USDC
debt to restore the health factor to ~1.35. One position, one threshold,
one rescue action.

- Track: **1 — Every Second Counts** (low-latency DeFi, Lasna testnet)
- Deadline: **2026-12-06 03:00 WIB**
- Wallet: Tzer0 testnet wallet `0x2d3162d14163E779B444D3362F73Aa22561e0fa0`
  (testnet only; Guardian funds are segregated in the Rescuer contract)
- Full design: [`DESIGN.md`](DESIGN.md)
- Deployment plan + run record: [`DEPLOYMENT_PLAN.md`](DEPLOYMENT_PLAN.md),
  [`PHASE2-RUN-RECORD.md`](PHASE2-RUN-RECORD.md)
- Submission draft: [`SUBMISSION.md`](SUBMISSION.md)

## Live deployment (2026-11-28, testnet only)

| Contract | Chain | Address |
|---|---|---|
| `Monitor` | Base Sepolia (84532) | `0xd5270fe92aba82df7f5265dc2a98b5768cbefc2d` |
| `ReactiveGuardian` | Lasna (5318007) | `0xc01cb9a332fe27ec970964ab7d3cf884f6e517dd` |
| `Rescuer` | Base Sepolia (84532) | `0x365fc9c148a1ec6a9227dc63377d2f1f01abfa41` |

Deploy txs: Monitor
[`0xf79f5cc96c712d88a0b00c965f3dbbe85c4c2359dcfc6bf031319dfee7218c33`](https://sepolia.basescan.org/tx/0xf79f5cc96c712d88a0b00c965f3dbbe85c4c2359dcfc6bf031319dfee7218c33),
Guardian
[`0xbec5cdbf726cc761e8c1176bf72109e84b68158ba87a3c6aa9abb4e8fdd8b331`](https://lasna.reactscan.net/tx/0xbec5cdbf726cc761e8c1176bf72109e84b68158ba87a3c6aa9abb4e8fdd8b331),
Rescuer
[`0xe946b27911eb3c3d7facb3afd1b3913b3242adfeccc17270e8c858ccc0bd228e`](https://sepolia.basescan.org/tx/0xe946b27911eb3c3d7facb3afd1b3913b3242adfeccc17270e8c858ccc0bd228e),
`setRescuer`
[`0xd523f9b0960a909524b8442857c4d78a835e52eaa99909130e0fa1b053e23dcd`](https://lasna.reactscan.net/tx/0xd523f9b0960a909524b8442857c4d78a835e52eaa99909130e0fa1b053e23dcd).

## The full loop — verified on-chain

| # | Step | Tx hash |
|---|---|---|
| 1 | `Monitor.checkHealth` → `HealthDropped` (HF 1.1752) | [`0x65b17b1022a73b51af13fda914ffec25274135ccf0d8b2ba0232cb7a2c154552`](https://sepolia.basescan.org/tx/0x65b17b1022a73b51af13fda914ffec25274135ccf0d8b2ba0232cb7a2c154552) |
| 2 | Lasna `react()` → `CallbackRequested` | [`0xb46ba6e413050a91d82d05b5b5a00653c20f3275b90c80e9a5dbed2e49f59806`](https://lasna.reactscan.net/tx/0xb46ba6e413050a91d82d05b5b5a00653c20f3275b90c80e9a5dbed2e49f59806) |
| 3 | Callback → `Rescuer.rescue()` → `Rescued` | [`0x6fc060b685570786f7044fde9c2f66ef106d8cd7a148b22dfc79940894b311d3`](https://sepolia.basescan.org/tx/0x6fc060b685570786f7044fde9c2f66ef106d8cd7a148b22dfc79940894b311d3) |

- **Health factor: 1.1752 → 1.3500** (final 1.34998), repaid **7.781595 USDC**,
  `wasPartial` false.
- **Latency: trigger → callback 2 seconds** (trigger and react in the same
  second, callback 2 s later).
- The callback tx was sent by the Reactive Signer through the **current**
  Omni callback proxy `0x476F…` — the corrected address, not the legacy one.
- After the loop: Guardian debt 0, reserves 4.973 lREACT (react cost
  ≈ 0.027 lREACT); Rescuer debt 0, reserves ≈ 0.02 ETH, 2.22 USDC left.
- Demo: supply 0.05 WETH ($83.08 collateral at oracle $1,661.70), borrow
  50 USDC (HF 1.4126), borrow +10.1 USDC (HF 1.1752, trigger armed).

## Reproduce the demo

```shell
forge build
forge test --fork-url https://sepolia.base.org   # 34 passing, 1 skipped (Unichain test needs its own fork)
```

Live reproduction (testnet, your own wallet — see
[`DEPLOYMENT_PLAN.md`](DEPLOYMENT_PLAN.md) §0–§3 for the full pre-flight,
faucets, and mandatory live-price recompute):
1. Fund Lasna lREACT via the faucet contract (0.1 Sepolia ETH → ~10 lREACT)
   and claim test USDC from the on-chain Aave faucet
   `0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc`.
2. Deploy `Monitor` (Base Sepolia), `ReactiveGuardian` (Lasna),
   `Rescuer` (Base Sepolia, callback proxy `0x476F…`).
3. `Guardian.setRescuer(Rescuer)` from the owner wallet, then fund both
   contracts via `depositTo()` reserves.
4. Supply WETH, borrow USDC to HF ≈ 1.17, call `Monitor.checkHealth`,
   watch Lasna react and the callback rescue back to HF ≈ 1.35.

The demo position from 2026-11-28 is left open (0.05 aWETH collateral,
$52.31 USDC debt, wallet holds 60.1 test USDC). To unwind it: repay the
USDC debt on the Aave Pool (`repay(USDC, amount, 2, wallet)`) and
withdraw the aWETH (`withdraw(WETH, type(uint256).max, wallet)`).
Testnet only — none of it has real value.

A real Aave V3 position on Base Sepolia is watched by an on-chain Monitor.
When its health factor drops below 1.20, a Reactive contract on Lasna
reacts and callbacks a Rescuer on Base Sepolia, which repays enough USDC
debt to restore the health factor to ~1.35. One position, one threshold,
one rescue action.

- Track: **1 — Every Second Counts** (low-latency DeFi, Lasna testnet)
- Deadline: **2026-12-06 03:00 WIB**
- Wallet: Tzer0 testnet wallet `0x2d3162d14163E779B444D3362F73Aa22561e0fa0`
  (testnet only; Guardian funds are segregated in the Rescuer contract)
- Full design: [`DESIGN.md`](DESIGN.md)
- Deployment plan (Phase 2, not executed): [`DEPLOYMENT_PLAN.md`](DEPLOYMENT_PLAN.md)

## Contracts

| Contract | Chain | Role |
|---|---|---|
| `Monitor` | Base Sepolia (84532) | Reads Aave HF, emits `HealthDropped` when HF < 1.20 |
| `ReactiveGuardian` | Lasna (5318007) | Subscribes to `HealthDropped`, requests rescue callback |
| `Rescuer` | Base Sepolia (84532) | Receives callback, repays USDC to restore HF to ~1.35 |

Interfaces in `src/interfaces/` are **hand-written from the public Reactive
docs** (dev.reactive.network). They are NOT imported from `reactive-lib`.

## Verified addresses (all checked on-chain, 2026-11-28)

| What | Address |
|---|---|
| Aave V3 Pool (Base Sepolia) | `0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27` |
| PoolAddressesProvider | `0xE4C23309117Aa30342BFaae6c95c6478e0A4Ad00` |
| **PoolDataProvider (CORRECT)** | `0xBc9f5b7E248451CdD7cA54e717a2BFe1F32b566b` |
| Aave test USDC (6dp) | `0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f` |
| aBasSepUSDC | `0x10F1A9D11CDf50041f3f8cB7191CBE2f31750ACC` |
| WETH (Base Sepolia) | `0x4200000000000000000000000000000000000006` |
| aWETH | `0x73a5bB60b0B0fc35710DDc0ea9c407031E31Bdbb` |
| Price oracle | `0x943b0dE18d4abf4eF02A85912F8fc07684C141dF` |
| Reactive system contract | `0x8888888888888888888888888888888888888888` |
| Callback proxy, Base Sepolia (**current**) | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |
| Callback proxy, Base Sepolia (legacy — DO NOT USE) | `0xa6eA49Ed671B8a4dfCDd34E36b7a75Ac79B8A5a6` |
| Callback proxy, Unichain Sepolia (**current**) | `0x775c9B990ADe401060B78D0e98684eEf8d2466C1` |
| Lasna lREACT faucet (Base Sepolia) | `0x2afaFD298b23b62760711756088F75B7409f5967` |
| Lasna lREACT faucet (Eth Sepolia) | `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434` |

**Correction:** an earlier briefing listed the DataProvider as
`0x3cB7B00B6C09B71998124196691e8bF2694De863`. That is **wrong on Base
Sepolia** — its `getAllReservesTokens()` reverts, while the provider
registry (`getPoolDataProvider()`) returns `0xBc9f…`. The contracts use
`0xBc9f…`. See `DESIGN.md`.

## Tests — 35 total (34 passing, 1 skipped by design on a Base fork)

```shell
forge build
forge test                                    # 26 local tests (mocks)
forge test --fork-url https://sepolia.base.org  # 26 local + 8 fork tests vs live Aave (1 Unichain test skips here)
forge test --fork-url https://sepolia.unichain.org --match-test testFork_UnichainProxyFeeModel  # the skipped Unichain proxy test, run for real
forge script script/DeployLocal.s.sol --rpc-url http://127.0.0.1:8545  # local deploy rehearsal (needs anvil running)
```

Local suite proves: monitor emits only below threshold, full cycle
Monitor → react → callback → rescue restores HF 1.175 → ~1.35 (repaid
7.764552 USDC at the $1,659.24 mock price), duplicate alerts don't
double-fire, a `Rescued` event clears the dedup state so a same-HF
re-run triggers again, wrong chain/contract and non-system callers are
ignored/rejected, partial rescue when the reserve is short. Payment
tests prove: a charge settles via `pay()` when reserves are empty, a
stranded charge settles via `coverDebt()` after a direct transfer,
`depositTo()` settles debt first then builds reserves, and charges
consume reserves before debt accrues. Fork suite pins every Aave
address above to live chain data and asserts the CURRENT callback
proxy fee model (218 bytes; 1100 / 80000 / 50000) on both Base and
Unichain Sepolia.

## Important notes

- **Funding route:** `depositTo()` reserves are PRIMARY
  (`SYSTEM.depositTo(Guardian)` on Lasna, proxy `depositTo(Rescuer)`
  on Base Sepolia). A direct balance is only the fallback — it settles
  nothing on its own; use `pay()` / `coverDebt()` (AbstractPayer
  semantics, dev.reactive.network/economy) to move it. Always re-check
  `debt()` after funding.
- **Callback proxy:** the current Omni proxy on Base Sepolia is
  `0x476F44b11F5C942c58f4c8E3d0300E5710743585` (218 bytes, fee getters
  1100 / 80000 / 50000). The legacy `0xa6eA49Ed…` (6,312 bytes, fee
  getters revert) is NOT used anywhere. Same-day re-confirmation of the
  proxy address is a pre-flight check in `DEPLOYMENT_PLAN.md` §0.
- **Demo math is price-sensitive:** WETH drifted $1,659.24 → $1,662.61
  → $1,665.12 across one day. The deployment plan makes a live oracle
  recompute MANDATORY before the trigger borrow, with HF pre-checks
  before `checkHealth()`.
- `lib/reactive-lib` and `lib/reactive-test-lib` were removed from this
  repo before publication: they are **not imported, built, or used by any
  contract or test**, and the install had triggered an execution-risk
  check. Do not switch the contracts to import them without explicit
  approval. The legacy test lib also targets the retired ReactVM model
  (`0xfffFfF`), not the current Omni system contract (`0x8888...`), so it
  would be wrong here anyway.
- No mainnet, no real money. The only keys ever involved are anvil's public
  test key (local rehearsal) and the Tzer0 testnet wallet (live deployment,
  with user go-ahead). The Phase 2 driver script that signed with that
  wallet is NOT in this repo — it loads the keystore from a local backup
  path and is excluded via `.gitignore`.
- `Pool.getAddressesProvider()` reverts on both Pool candidates via cast —
  recorded as an anomaly in `DESIGN.md`. The provider registry and
  `getReserveData()` prove `0x8bAB…` is the live Pool.
