---
name: world
description: Integrate with World (world.xyz), the Solana prediction market built into Phantom that settles in CASH (Bridge/Stripe stablecoin). Covers the prediCt market program, YES/NO Token-2022 outcome tokens, complete-set split/merge, DFlow-routed maker quotes (JanusFI, BisonFI), the open market catalog and order proxies, resolution and payout, and the trust and custody risks. Use when reading World markets, quoting or placing bets, holding outcome tokens, or building anything on world.xyz.
---

# World (world.xyz) Prediction Market Integration Guide

> **Unofficial.** World publishes no public developer docs: `docs.world.xyz` needs an access code, and there is no published IDL for `prediCt` or its makers. Everything here comes from Chainstack's independent on-chain research ([chainstacklabs/world-xyz-research](https://github.com/chainstacklabs/world-xyz-research), commit `ecd347a`, 2026-11-24). Addresses were verified 2026-07-10, and the off-chain endpoints 2026-09-11. Before you rely on any address, endpoint, discriminator or account order, re-check it on mainnet (`getAccountInfo`, `simulateTransaction`), because all four programs are upgradeable and prediCt has already been upgraded once.

## What World is

- A binary prediction market on Solana mainnet-beta, launched 2026-07-01 and embedded in Phantom and world.xyz.
- Each market is a YES/NO pair of **Token-2022** mints with 6 decimals. A winning token redeems for 1 CASH and a losing token for 0.
- Collateral is **CASH**, Bridge's (Stripe's) stablecoin. It is Token-2022 with 6 decimals and is not a World asset.
- The on-chain protocol is a fee-free complete-set vault: `1 CASH ⇔ 1 YES + 1 NO`. It contains **no pricing math**. Prices and fees come from off-chain maker quotes.

## Core addresses (mainnet)

| Thing | Address |
|---|---|
| prediCt (market program, Anchor, IDL withheld) | `prediCtPZCttYMvm2W3PtxmMxLmT1dtN7riU6Cxh6tM` |
| JanusFI (World's own maker, shares prediCt upgrade key) | `JanusXpm3gsW3c9ErNoUgHppL8dGLvZKB7uekkJEYFP` |
| BisonFI (independent maker) | `2DNbzPochEcyCcWMbL4d9S3u9QqQEj5bbe6cSZFvKsbh` |
| DFlow orchestrator (RFQ router, IDL published) | `DF1ow4tspfHX9JwWJsAb9epbkA8hmpSEAtxXy1V27QBH` |
| CASH mint | `CASHx9KJUStyftLFWGvEVf59SGeG9sh5FfcnZMVPCASH` |
| Operator key (creates, resolves, pays and closes every market) | `DDucv2DeUsTsg1rfAcWAnUSUVpqfdHEzxX66ARB2JYVg` |
| prediCt event authority | `3szuQmavzLtzPitk9LbuUtcRd6W3299f7zNGNKD5vK82` |
| Token-2022 program | `TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb` |

The full table, including upgrade authorities and the CASH freeze and clawback authorities, is in [resources/addresses.md](resources/addresses.md).

## Off-chain surfaces

| Host | Use | Access |
|---|---|---|
| `https://markets-api-proxy.world-xyz.workers.dev/api/v1/markets` | Market catalog, paginated by `cursor`. Per market: `yesBid/yesAsk/noBid/noAsk`, volume, open interest, `rules`, `metadata.chainlink_market_id`, `disputeWindowSeconds`, and `accounts` → `marketLedger`, `yesMint`, `noMint`, `isInitialized`. | Open, no key. The researchers sent `origin: https://world.xyz`. |
| `https://aggregator-api-proxy.world-xyz.workers.dev/order` | Fillable maker quote plus a fully built transaction for outcome tokens (DFlow `/order` shape). `routePlan` venue is `DFlow Prediction Market Router`. A `platformFee` appears when `userPublicKey` is passed. | Open, no key |
| `aggregator-api-proxy…/quote` | Rejects outcome tokens with `use_order_endpoint_for_prediction_markets` | Use `/order` instead |
| `https://quote-api.dflow.net` | DFlow production Trading API | Needs an `x-api-key` header (apply at pond.dflow.net) |
| `https://dev-quote-api.dflow.net` | DFlow dev | Keyless, but returns `route_not_found` for World mints |
| `https://api.world.xyz` | World backend | Cloudflare 403. Not usable. |
| `https://m.world.xyz/<mint>` | Outcome-mint metadata JSON | Open. Returns 404 after the market closes. |

The `*.workers.dev` proxies are undocumented internal endpoints behind World's web app. They can change or close without notice. Treat them as best-effort, and confirm that using them programmatically is allowed before you build production flows on them.

DFlow `/order` prediction-market parameters: `isNativePredictionMarketOutput`, `predictionMarketSlippageBps`, `predictionMarketInitPayer`, `predictionMarketInitPayerMustSign`, `initPredictionMarketCost`. Token-2022 mints must use `GET /order`, not `/intent`. See the DFlow docs at https://pond.dflow.net/llms.txt.

## How a trade works

1. **Buy one leg** (YES or NO): request a quote from `/order` (CASH → outcome mint). The server picks the maker, sets slippage and the fee, and returns a transaction. The user signs and submits it. On-chain the route is DFlow → JanusFI/BisonFI → `prediCt.split`. The maker keeps the other leg, or fills straight from inventory.
2. **Sell or exit early**: reverse `/order` (outcome mint → CASH). The maker pairs the legs and calls `prediCt.merge`.
3. **Resolve**: the operator key calls `determine_outcome(u16)`, where `0` means NO and `10000` means YES. There is no on-chain oracle, proof or dispute instruction. Chainlink Data Streams and CRE feed the operator off-chain.
4. **Pay out**: the operator calls `redeem_outcome_for_user` and pushes CASH to winners. There is **no user claim step**. Losers are burned through `burn_worthless_outcome`.
5. **Close**: `close_market` tears down the market, mints and vault. After that the market account returns `null`.

### Price and fee

- Price per token = CASH paid ÷ tokens received, which is the implied probability.
- YES price + NO price is greater than 1. The excess is the maker and platform take.
- The fee is a **per-fill parameter**: DFlow `fill_order.platform_fee_ubps` is set by whoever builds the transaction. Observed `/order` fees follow roughly `feeBps ≈ 800 × (1 − price)`, which ranges from about 8% on long shots to about 0% on near-certainties. Don't hard-code a fee; read it from each quote.

## Direct split and merge (permissionless, no maker)

`prediCt.split` and `prediCt.merge` can be called by any wallet at an exact 1.0 basis with no spread. This was verified on mainnet. The program only checks that the caller signs and owns the CASH source account. Use these calls to mint or redeem complete sets. You still need a counterparty to end up holding only one leg.

- Instruction data: `sha256("global:split")[:8]` (`7cbd1b2bd8289342`) or `sha256("global:merge")[:8]` (`948dec2fae7e456f`), followed by a `u64` little-endian amount in raw CASH units (6 decimals).
- Accounts, in order (11 total):

| # | Account | Signer | Writable |
|---|---|---|---|
| 0 | user wallet | ✓ | ✓ |
| 1 | market (`marketLedger`) | | ✓ |
| 2 | CASH mint | | ✓ |
| 3 | YES mint | | ✓ |
| 4 | NO mint | | ✓ |
| 5 | user CASH ATA (Token-2022) | | ✓ |
| 6 | market CASH vault | | ✓ |
| 7 | user YES ATA (Token-2022) | | ✓ |
| 8 | user NO ATA (Token-2022) | | ✓ |
| 9 | Token-2022 program | | |
| 10 | Token-2022 program | | |

- ATAs are derived with the Token-2022 program ID. Before a split, create the YES and NO ATAs idempotently (ATA program instruction `1`).
- The vault and mints are read from the 320-byte Market account: offset `40` is the CASH mint, `72` YES, `104` NO, and `136` vault. The Anchor discriminator is `dbbed53700e3c69a`. You can also take them from the catalog's `accounts` map. PDA seeds are **not** known, so don't try to derive market addresses.
- Always run `simulateTransaction` before sending. Calls fail once a market is resolved or closed.

## Trust and custody risks

Surface these to the user whenever World money is involved:

- One operator key decides every outcome. There is no on-chain oracle, dispute window or refund path, so a misresolution can't be fixed on-chain.
- All four programs (prediCt, JanusFI, BisonFI, DFlow) are upgradeable. JanusFI shares prediCt's upgrade key.
- Outcome mints carry a **permanent delegate**, which is the Market PDA. The protocol can move or burn any holder's position.
- CASH has an issuer-held permanent delegate, freeze authority and clawback. Bridge can freeze or burn any CASH account.
- The wallet cash-out flow can pay sell proceeds to a destination outside the user's wallet (`swap_with_destination`). When you build sells, set the destination explicitly.

Full analysis: [resources/trust-model.md](resources/trust-model.md).

## Gotchas

- Every outcome token and CASH account is **Token-2022**. Using the legacy SPL Token program ID silently derives the wrong ATAs.
- Market accounts disappear after settlement. Historical state lives in transactions, and BisonFI pool accounts (2048 B, magic `PREDMKT\0`, market at offset 48) outlive their markets.
- Market timestamps in instruction data are in **milliseconds**.
- Each trader has a user settings PDA (113 B, discriminator `93e578389e564dd1`, owner at offset 8). Current trades include `create_user_settings_idempotent`.
- Quotes and fees depend on the route. Read `outAmount`, `priceImpactPct` and `platformFee` from each `/order` response.

## Resources

- [resources/reference.md](resources/reference.md): instruction set and discriminators, account rosters, Market layout, a worked trade decode, the DFlow router, and off-chain surfaces.
- [resources/addresses.md](resources/addresses.md): every address with its authority and how it was verified.
- [resources/trust-model.md](resources/trust-model.md): control and risk analysis.
- [resources/dflow-idl.json](resources/dflow-idl.json): DFlow `swap_orchestrator` Anchor IDL (on-chain).
- Upstream research and Python reproduce scripts: https://github.com/chainstacklabs/world-xyz-research
- Limit orders on World: https://github.com/chainstacklabs/world-xyz-limit-orders
- DFlow Trading API docs: https://pond.dflow.net/llms.txt
