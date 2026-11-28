# Demo video script — Liquidation Guardian (< 3 minutes)

Record the screen (no face cam needed). Keep narration short and show the
explorers, not slides. Total target: ~2 min 30 s. The loop already ran
live on 2026-11-28 — this video replays the evidence and, if you re-run
it, the live demo. Do NOT show any wallet seed, private key, or keystore.

## 0:00–0:20 — The problem (show Aave position)

- On screen: sepolia.basescan.org, the Aave Pool position for the wallet
  `0x2d31…e0fa0` — or the README's live-deployment table.
- Say: "This is a real Aave position on Base Sepolia: 0.05 WETH collateral,
  60 USDC debt. Its health factor is 1.17 — below the 1.20 safety line.
  Normally that means liquidation risk until someone notices. Here, a
  Reactive contract notices in about a second."

## 0:20–0:45 — The three contracts (show the repo)

- On screen: github.com/Velt89/liquidation-guardian, `src/` — Monitor,
  ReactiveGuardian, Rescuer.
- Say: "Three small contracts. A Monitor on Base Sepolia watches the
  health factor. A Reactive contract on Lasna subscribes to its alert.
  A Rescuer on Base Sepolia repays the debt. No keeper, no bot, no
  off-chain trigger."

## 0:45–1:20 — Tx #1: the trigger (show the explorer)

- On screen: tx
  `0x65b17b…54552` on sepolia.basescan.org, Logs tab — the `HealthDropped`
  event, HF `1.1752e18`.
- Say: "The Monitor reads the health factor from Aave and emits
  HealthDropped. That event is the origin — everything else follows
  from it."

## 1:20–1:50 — Tx #2: the reaction (show Reactscan)

- On screen: tx `0xb46ba6…59806` on lasna.reactscan.net — to the system
  contract `0x8888…`, with the Guardian's `CallbackRequested` log.
- Say: "Same second, Lasna reacts and asks for a callback to the
  Rescuer. No human in the loop."

## 1:50–2:30 — Tx #3: the rescue (show the explorer + result)

- On screen: tx `0x6fc060…11d3` on sepolia.basescan.org, Logs tab — the
  `Rescued` event: health factor before `1.1752`, after `1.34998`,
  repaid `7.781595` USDC. Then show the current position: HF ≈ 1.35.
- Say: "Two seconds after the trigger, the callback lands through the
  Reactive proxy and repays 7.78 USDC. Health factor: 1.17 back to 1.35.
  The rescue amount is computed on-chain from live Aave data, so it
  stays correct even if the price moves. That's the whole loop."

## Closing line (optional, 5 s)

- "Liquidation Guardian — Track 1, Reactive Omni Buildathon. Repo and
  all three transaction hashes are in the submission."

## Recording notes

- If re-running the demo live instead of replaying: borrow first to
  HF ≈ 1.17, start recording, run `checkHealth`, then wait ~10 s and
  show the Reactscan + Basescan tabs as the txs land. The dedup clears
  itself on the `Rescued` event, so a re-run works without a reset.
- Keep the video under 3:00 — cut the repo walkthrough first if long.
- Export 1080p, upload unlisted/public, paste the link into
  SUBMISSION.md and the DoraHacks form.
