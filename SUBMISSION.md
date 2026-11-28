# DoraHacks submission draft — Liquidation Guardian

**Do not submit this file itself. Paste its fields into the DoraHacks
submission form for the Reactive Omni Buildathon.**

- **Project title:** Liquidation Guardian
- **Track:** Track 1 — Every Second Counts
- **Team:** velt (solo)
- **Repository (public):** https://github.com/Velt89/liquidation-guardian
- **Demo video:** https://youtu.be/_tJjxHGfmV0 (88.6 s, uploaded 2026-11-28; script in DEMO-VIDEO-SCRIPT.md)

## Description (one paragraph)

A real Aave V3 position on Base Sepolia is protected by a Reactive
contract on Lasna. When the position's health factor drops below 1.20, an
on-chain Monitor emits an event, the Reactive contract reacts within the
same second, and a callback to a Rescuer contract on Base Sepolia repays
just enough USDC debt to restore the health factor to ~1.35 — in 2 seconds
end to end, with no keeper, no bot, and no off-chain trigger. The rescue
amount is computed on-chain from live Aave data, so it stays correct if
the oracle price moves.

## Deployed contracts (testnet)

| Contract | Chain | Address |
|---|---|---|
| Monitor | Base Sepolia (84532) | `0xd5270fe92aba82df7f5265dc2a98b5768cbefc2d` |
| ReactiveGuardian | Lasna (5318007) | `0xc01cb9a332fe27ec970964ab7d3cf884f6e517dd` |
| Rescuer | Base Sepolia (84532) | `0x365fc9c148a1ec6a9227dc63377d2f1f01abfa41` |

## Full loop — transaction hashes (the required proof)

| # | Step | Tx hash |
|---|---|---|
| 1 | `Monitor.checkHealth` → `HealthDropped` (HF 1.1752) | [`0x65b17b1022a73b51af13fda914ffec25274135ccf0d8b2ba0232cb7a2c154552`](https://sepolia.basescan.org/tx/0x65b17b1022a73b51af13fda914ffec25274135ccf0d8b2ba0232cb7a2c154552) |
| 2 | Lasna `react()` → `CallbackRequested` | [`0xb46ba6e413050a91d82d05b5b5a00653c20f3275b90c80e9a5dbed2e49f59806`](https://lasna.reactscan.net/tx/0xb46ba6e413050a91d82d05b5b5a00653c20f3275b90c80e9a5dbed2e49f59806) |
| 3 | Callback → `Rescuer.rescue()` → `Rescued` | [`0x6fc060b685570786f7044fde9c2f66ef106d8cd7a148b22dfc79940894b311d3`](https://sepolia.basescan.org/tx/0x6fc060b685570786f7044fde9c2f66ef106d8cd7a148b22dfc79940894b311d3) |

- **Health factor: 1.1752 → 1.3500**, repaid **7.781595 USDC**,
  `wasPartial` false.
- **Latency: trigger → callback 2 seconds.**
- The callback was delivered by the Reactive Signer through the current
  Omni callback proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`.

## What the judges should check

1. Tx #1 on sepolia.basescan.org: the `HealthDropped` event from the
   Monitor (topic `0xa261d772…`), HF `1.1752e18`.
2. Tx #2 on lasna.reactscan.net: the reactive transaction to the system
   contract `0x8888…`, with the Guardian's `CallbackRequested` log.
3. Tx #3 on sepolia.basescan.org: sent by the Reactive Signer to the
   callback proxy `0x476F…`, with the Rescuer's `Rescued` event
   (HF before `1.1752e18`, after `1.34998e18`, repaid `7781595` = 7.781595
   USDC, `wasPartial` false).
4. The contracts are small and auditable (`src/Monitor.sol`,
   `src/ReactiveGuardian.sol`, `src/Rescuer.sol`); interfaces are
   hand-written from the public Reactive docs, no `reactive-lib` import.
5. Tests: `forge test --fork-url https://sepolia.base.org` — 34 passing,
   1 skipped by design (the Unichain proxy test needs its own fork).

## Checklist before submitting

- [x] Public repo with the deployed addresses and loop tx hashes (pushed 2026-11-28, commit `ac2ab089eaa79aa5ee8bf9e947fbbaff8e3a2c24`)
- [x] Full loop ran live on testnet (2026-11-28)
- [x] Demo video recorded (< 3 min) and link pasted above (uploaded 2026-11-28: https://youtu.be/_tJjxHGfmV0)
- [ ] Form submitted on DoraHacks before **2026-12-06 03:00 WIB**
