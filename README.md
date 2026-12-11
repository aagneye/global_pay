# GlobalPay

**A universal crypto spending wallet for the real world.** One wallet. Your own contactless bank card is the key. Scan a UPI or PromptPay QR, pay in USDC, and the merchant is paid in local currency.

> **Demo site:** <https://globalpay-aevum.vercel.app> (testnet only) &middot; **Runbook:** [docs/aevum.md](docs/aevum.md) &middot; Built for the QDay Aevum Builder Challenge.

Many people hold their money in stablecoins, but the shops around them take local QR payments in local currency. GlobalPay closes that gap:

- **One wallet.** A non-custodial embedded wallet holds your USDC. You never need a gas token, because the backend's relayer pays the gas.
- **Your card is your key.** Tap your own contactless debit or credit card on your phone to register it. Once registered, every payment asks for that same card tap and your fingerprint. No special crypto card.
- **Scan the QR the shop already shows.** India's **UPI** and Thailand's **PromptPay** QRs are supported.
- **The merchant is paid in local currency:** rupees in India, baht in Thailand. The merchant never touches crypto and installs nothing.

The payout partners (UPI and PromptPay payouts, KYC, exchange) are **simulated**, so nothing here moves real money. Everything runs on a testnet or a local chain.

## How a payment works

```mermaid
flowchart LR
  A["Flutter app"] -- "1. scan QR, get quote" --> B["Backend"]
  W["User's embedded wallet"] -- "2. sign USDC authorization" --> A
  A -- "3. submit signature" --> B
  B -- "4. pay(), relayer pays gas" --> C["GlobalPaySettlement (EVM chain)"]
  C -- "5. PaymentReceived" --> B
  B -- "6. pay local currency (simulated)" --> M["UPI / PromptPay merchant"]
  B -- "7. markSettled or refund" --> C
```

1. **Quote.** The user scans a UPI or PromptPay QR. The backend prices it at the live USDC rate plus a spread, locks the quote for 60 seconds, and signs it (EIP-712).
2. **Authorization.** The user's wallet signs a gasless USDC authorization (EIP-3009 `ReceiveWithAuthorization`) bound to that one quote: `nonce = quoteId`, expiring with the quote. If a card key is registered, the app first asks for the card tap, and then the fingerprint.
3. **Submit.** The app sends the signature to the backend.
4. **Relayer `pay()`.** The backend relayer calls `pay()` on the settlement contract and pays the gas. The contract checks the quote, pulls exactly the quoted USDC from the payer, and records the payment.
5. **Event.** The backend's indexer sees `PaymentReceived` and checks it against the stored quote.
6. **Payout.** The (simulated) payout partner pays the merchant in rupees or baht.
7. **Settle or refund.** The operator key calls `markSettled` (the USDC goes to the treasury) or, if the payout failed, `refund` (the USDC goes back to the payer). An unclear payout is never settled or refunded automatically; see [ADR 0008](docs/adr/0008-payout-outcomes-and-reconciliation.md).

More detail: [architecture](docs/architecture.md) and [the contracts](contracts/README.md).

## Your card is your key

- The app reads the card over NFC (reader mode): the card number (the EMV PAN, over ISO-DEP), or the tag's UID if it can't.
- It keeps only `sha256(device salt ‖ identifier)` and the last 4 digits, in the phone's secure storage. The card number is never stored or sent anywhere.
- Another card doesn't match, so nothing is signed.
- **What this is not.** It is a possession factor that the phone enforces, not a cryptographic proof from the card: EMV cards never expose their keys to apps. Production would bind the card through issuer tokenisation or the card's dynamic cryptograms.
- Tapping your phone at a shop's card terminal (POS) is not built. It needs an approved card-emulation partner.

## Repository layout

| Path | What | Stack |
|---|---|---|
| [`apps/mobile`](apps/mobile) | User app | Flutter, Riverpod, go_router |
| [`apps/web`](apps/web) | Static demo site for the Aevum entry | HTML, CSS |
| [`services/api`](services/api) | Quotes, relayer, indexer, payouts | TypeScript, Fastify, viem, Prisma/Postgres |
| [`contracts`](contracts) | Settlement contract | Solidity, Foundry, OpenZeppelin |
| [`packages/fixtures`](packages/fixtures) | Shared PromptPay QR test vectors | JSON |
| [`docs`](docs) | Scope, architecture, decisions, roadmap, setup | Markdown |

## Docs

- [Product scope](docs/scope.md): the idea, markets and risks (written for the original Thailand-first plan; the global positioning above replaces its "chosen direction")
- [Architecture](docs/architecture.md): components, payment flow, state machines, signatures, keys and roles
- [Decision records](docs/adr): gasless USDC, embedded wallet, TypeScript backend, partner ports, immutable contract, chain as source of truth, payout outcomes, Add money proved on-chain, tap to pay
- [Roadmap](docs/roadmap.md): the build in iterations, with action steps
- [Research: production rails](docs/research/production-rails.md): payout partners, onramps and tap-to-pay, with endpoints and regulation
- [Setup](docs/setup.md): toolchain and how to run each part
- [Contracts](contracts/README.md): the settlement contract, its roles, a local chain, and deploying to a testnet
- [Threat model](docs/security.md): assets, actors, trust boundaries, and threats per component with today's controls and the gaps
- [Key rotation runbook](docs/runbooks/key-rotation.md): replacing every key and secret safely, and what to do if one leaks
- [Launch checklist](docs/launch-checklist.md): what must be true before real money, as automated checks and sign-offs

## Quick start

Clone, then fetch the contract libraries (git submodules):

```bash
git clone https://github.com/aagneye/global_pay.git
```

```bash
cd global_pay && git submodule update --init
```

```bash
docker compose up -d
```

```bash
cd contracts && forge test
```

```bash
cd services/api && npm install && npm test
```

If port 5432 is already in use, see [docs/setup.md](docs/setup.md#2-database).

```bash
cd apps/mobile && flutter pub get && flutter test
```

See [docs/setup.md](docs/setup.md) for the full setup, including the Android toolchain and Foundry. To pay on a local chain, follow [services/api/README.md](services/api/README.md) and [apps/mobile/README.md](apps/mobile/README.md#run-against-a-local-chain).

## Status

> **Iterations 1–6 and 8–11 of 11 are done.** Iteration 7 (deploying to a public testnet) waits on testnet funding. A signed release needs the owner's upload key, and email sign-in needs the owner's Privy app (see the [roadmap](docs/roadmap.md)).
> - The architecture skeleton and docs are in place.
> - The settlement contract is implemented and tested.
> - The backend signs users in, runs mock KYC, and returns signed quotes for PromptPay and UPI QRs.
> - The full payment loop works on a local chain: pay, simulated local-currency payout, then settle or refund.
> - The Flutter app runs the whole flow on the Android emulator: sign in, KYC, scan, confirm, pay, and follow the payment until it settles.
> - Card key: register your own contactless card over NFC and require its tap before anything is signed.
> - Tap to pay: hold phones together (or scan a QR) to identify the payer, who approves a gasless USDC transfer.
> - Add money: buy USDC through MoonPay (or a local simulator), shown as added only once the USDC is proved on-chain; incoming deposits show in history.
> - Payouts are confirmed, not trusted: idempotent retries, an UNKNOWN outcome that's never settled or refunded automatically, partner webhooks, and an operator console. A Xendit sandbox adapter is in place but not yet run against Xendit.
> - Production hardening: rate limits, log redaction, production refusing test settings, release builds with HTTPS only, no test keys, R8 and a release key, and an app that checks what its wallet signs.
> - Sign-in with an email code through Privy's embedded wallet; the dev wallet remains for debug builds and tests.
>
> Nothing moves real money. Partners (exchange, e-money operator, PromptPay and UPI payouts, KYC) are simulated, and everything runs on a testnet or a local chain.

## Q-Day (Aevum Builder Challenge)

GlobalPay targets the QDay Aevum testnet (chain 44005) with its test stablecoin tUSD8: [demo site](https://globalpay-aevum.vercel.app), [runbook](docs/aevum.md), [decision record](docs/adr/0011-aevum-testnet.md). The settlement contract is **not deployed to Aevum yet**: it is waiting on testnet funds, and the runbook and the demo site list the contract and the payment transactions as soon as they exist.

## Baseline

This project was first written on 12–15 November 2026, before the Q-Day build window (16 November to 11 December). The Aevum work was done on 9–10 December 2026: the chain and token settings, the Shanghai build of the contracts, the testnet helper script, the tUSD8 labels in the app, the demo site, and removing the code for other chains. On 2026-12-11 the git history was rebuilt as a series of small commits from the finished code, so the commit dates all show that day and do not show when each part was written: the dates in this section are the record.

## License

MIT ([LICENSE](LICENSE)).
