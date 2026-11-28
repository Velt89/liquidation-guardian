# Liquidation Guardian — Phase 2 run record (LIVE, testnet only)

Date: 2026-11-28. Deployer/user wallet: 0x2d3162d14163E779B444D3362F73Aa22561e0fa0 (Tzer0 testnet wallet).
All testnet, no real money. Driver: phase2.mjs, state: phase2-state.json.

## Pre-flight (fresh, same day) — PASS
- Balances: Base Sepolia 0.391386 ETH, Sepolia 0.649482 ETH, Lasna 0, test USDC 0.
- Oracle WETH $1,661.70 (8dp 166169979709), USDC $0.99990627.
- Gas: Base Sepolia 6 gwei, Lasna 100 gwei.
- Proxy 0x476F44b11F5C942c58f4c8E3d0300E5710743585: codesize 218, fee getters 1100/80000/50000.
- Lasna system 0x8888…: fee getters 1000/100000/50000. Debts/reserves 0 on both sides.
- HF before: max uint (no debt).

## Faucets
- lREACT: 0.1 Sepolia ETH → faucet 0x9b9BB25f1A81078C544C829c5EB7822d747Cf434, `request(W)`.
  Tx 0x6c5034c5e5c8acd09544deb350dbf321f30525c04c6580a255e2f4731f324680 (Sepolia, block 12226724).
  Lasna balance after: 10.5 lREACT.
- Test USDC: on-chain Aave faucet 0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc (Sourcify-verified,
  isPermissioned=false, USDC owner = faucet), `mint(USDC, W, 10 USDC)`.
  Tx 0x0c02a3b291bd45adb76115e01af824cf4a31633351cfd8df7f161cb83fdb4e7a (Base Sepolia, block 64522332).
  Note: Sepolia RPC OnFinality flaked once with a Cloudflare page; publicnode added as fallback.
  The staging.aave.com web UI was NOT needed — no browser step.

## Deployed contracts
| Contract | Chain | Address | Deploy tx | Block | Gas used |
|---|---|---|---|---|---|
| Monitor | Base Sepolia | 0xd5270fe92aba82df7f5265dc2a98b5768cbefc2d | 0xf79f5cc96c712d88a0b00c965f3dbbe85c4c2359dcfc6bf031319dfee7218c33 | 64522382 | 226,035 |
| ReactiveGuardian | Lasna | 0xc01cb9a332fe27ec970964ab7d3cf884f6e517dd | 0xbec5cdbf726cc761e8c1176bf72109e84b68158ba87a3c6aa9abb4e8fdd8b331 | 9416732 | 894,355 |
| Rescuer | Base Sepolia | 0x365fc9c148a1ec6a9227dc63377d2f1f01abfa41 | 0xe946b27911eb3c3d7facb3afd1b3913b3242adfeccc17270e8c858ccc0bd228e | 64522428 | 979,248 |
| setRescuer (EOA) | Lasna | — | 0xd523f9b0960a909524b8442857c4d78a835e52eaa99909130e0fa1b053e23dcd | 9416736 | 60,375 |

Subscriptions confirmed on-chain via system-contract events in the deploy/setRescuer
receipts: (84532, Monitor, HealthDropped 0xa261d772…) and (84532, Rescuer, Rescued 0xc9155810…).

## Funding (depositTo primary route)
- Guardian: SYSTEM.depositTo 5 lREACT, tx 0xf29c0a9c701d3f1bae7f966d8daccce94f4a2922f2008a8bbc3d629496a0a634 (Lasna block 9416744).
  After: debt 0, reserves 5 lREACT.
- Rescuer: proxy depositTo 0.02 ETH, tx 0x3065ca1293549f387d845281948da3f15aba0fb70a76e9dd6082131bb96cc119 (Base block 64522493).
  After: debt 0, reserves 0.02 ETH.
- Reserve: 10 USDC → Rescuer, tx 0x8ba1b5221a91c9be04ebba75fcfa9ae501ee437f6e358b44c4ee1c38fa9f4402 (Base block 64522517).
  Rescuer USDC after: 10,000,000 (10 USDC).

## Wiring verification (before demo)
- Guardian MONITOR() = Monitor, rescuer() = Rescuer, lastAlertHf = 0.
- Guardian debt 0 / reserves 5 lREACT; Rescuer debt 0 / reserves 0.02 ETH; Rescuer USDC 10.

## Position (live oracle $1,661.70 → collateral $83.08, trigger debt $60.10)
- A supply 0.05 WETH via Gateway depositETH: tx 0x5e94b2f0410a3b39fd69359472c186458bcb7d7a3515124582257209785b157c (block 64522690, gas 200,306). Collateral 8,308,498,985 (8dp), HF max.
- B borrow 50 USDC: tx 0x8c13d7d21e77bdcbe66abf673ff7123e25ee086f1a7b044a15ef99526120c9a2 (block 64522693, gas 277,047). HF 1.4126 (> 1.20 ✓).
- C borrow 10.1 USDC: tx 0xcdb1d27f752e7b37004fb452bb3eaaccccb70d8404bd974f3ac7484b3b3b2d8d (block 64522710, gas 240,713). HF 1.1752 (< 1.20 ✓), debt $60.09.

## Full loop — COMPLETE
| # | Step | Tx hash | Chain | Block | Timestamp |
|---|---|---|---|---|---|
| 1 | Monitor.checkHealth → HealthDropped | 0x65b17b1022a73b51af13fda914ffec25274135ccf0d8b2ba0232cb7a2c154552 | Base Sepolia | 64522755 | 1795826419 |
| 2 | Lasna react → CallbackRequested | 0xb46ba6e413050a91d82d05b5b5a00653c20f3275b90c80e9a5dbed2e49f59806 | Lasna | 9416796 | 1795826419 |
| 3 | Callback → Rescuer.rescue → Rescued | 0x6fc060b685570786f7044fde9c2f66ef106d8cd7a148b22dfc79940894b311d3 | Base Sepolia | 64522761 | 1795826421 |

- HealthDropped event verified in tx #1 receipt: user 0x2d31…, HF 1.1752e18, collateral $83.08, debt $60.09.
- React tx: status 1, gasUsed 100,171, gasPrice 100 gwei, from validator 0x038e06667e42782e571eab20432b9237f9bd6b82 to SYSTEM 0x8888…; Guardian CallbackRequested log present.
- Callback tx: from Reactive Signer 0xf9f61c1d3325e2d4abb55dd9e0db84f7a0d914b0 to the CURRENT proxy 0x476F… (proves the corrected proxy delivers), gas limit 1,000,000.
- Rescued event: HF 1.1752 → 1.3500, repaid 7.781595 USDC, wasPartial false.
- Final HF 1.34998, debt $52.31, collateral $83.08.
- Latencies: trigger → react 0 s (same second), react → callback 2 s, trigger → callback 2 s.
- Guardian reserves after: 4.9730695 lREACT (react cost ≈ 0.027 lREACT), debt 0, lastAlertHf 0 (dedup cleared by Rescued event).
- Rescuer reserves after: 0.0199977 ETH, debt 0; Rescuer USDC left 2,218,405 (2.22 USDC).

## Spend / remaining balances
- Sepolia ETH: 0.649482 → ~0.549 (0.1 to faucet + gas).
- Base Sepolia ETH: 0.391386 → 0.321340 (0.05 supply + 0.02 Rescuer deposit + ~0.00005 gas). Spare ≥ 0.10 ETH rule: satisfied.
- Lasna lREACT: 0 → 10.5 → 5.2987 remaining (5 depositTo + ~0.20 deploy/setRescuer/react).
- Wallet still holds: 0.05 aWETH collateral, 60.1 test USDC (borrowed), 52.31 USDC debt — demo position left open (testnet, no value).

## Unverified / notes
- `SYSTEM.getCallbacks(reactTxHash)` returned [] when queried (twice). The callback is proven directly
  by the Rescued event + callback tx from the proxy; getCallbacks may record under a different key or
  with delay. Not blocking for submission (the three tx hashes + events are the evidence).
- `eth_getLogs` range limits: Lasna caps range (use a recent fromBlock); sepolia.base.org caps at ~200
  blocks (use a narrow fromBlock or the OnFinality endpoint).
- No DoraHacks registration/submission, no GitHub push (per scope).
