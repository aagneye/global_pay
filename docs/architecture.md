# Architecture

This document describes the architecture of GlobalPay on testnet. A user scans a Thai PromptPay QR in the Flutter app, pays with USDC on an EVM testnet, and sees the baht payout (simulated, or Xendit's sandbox) settle or refund. Users can also add money (MoonPay's sandbox or a local simulator) and pay each other by tapping phones.

## Goals and non-goals

**Goals**
- Prove the full payment loop end to end: scan, quote, sign, pay on-chain, pay out, settle or refund.
- Users never need ETH for gas, and never hand custody of their funds to GlobalPay before they pay.
- Every external partner sits behind an interface, so real partners can replace the simulated ones without touching core logic.

**Non-goals for the demo**
- Real money, mainnet, or live partner accounts (exchange, e-money, PromptPay payout, KYC). Payout and onramp partners run in their sandboxes; KYC is a mock.
- Card issuing, USDT support, or countries other than Thailand.

## System overview

```mermaid
flowchart LR
  subgraph Phone["Flutter app (apps/mobile)"]
    UI["Screens: scan, confirm, status"]
    W["WalletService (embedded wallet)"]
  end

  subgraph Server["Backend (services/api)"]
    API["HTTP API (Fastify)"]
    Q["Quotes + EIP-712 signer"]
    R["Relayer"]
    I["Indexer"]
    P["Payout worker"]
    DB[("Postgres")]
  end

  subgraph Chain["EVM chain"]
    S["GlobalPaySettlement"]
    U["USDC"]
  end

  X["Payout partner (simulated or Xendit sandbox)"]
  M["PromptPay merchant"]

  UI --> API
  W -. "signs typed data" .-> UI
  API --> Q
  API --> R
  R -- "pay / markSettled / refund" --> S
  S -- "receiveWithAuthorization" --> U
  S -- "PaymentReceived event" --> I
  I --> P
  P --> X
  X -- "THB" --> M
  API --- DB
  I --- DB
  P --- DB
```

## Components

### Mobile app: `apps/mobile` (Flutter)

| Layer | Folder | Responsibility |
|---|---|---|
| App shell | `lib/app/` | `MaterialApp.router`, routes (`go_router`), theme |
| Core | `lib/core/` | Config from `--dart-define`, Riverpod providers, shared widgets, errors |
| Domain | `lib/domain/` | Pure Dart models (money, quote, payment, onramp, tap-to-pay request, PromptPay QR), the PromptPay parser, and the check of what a wallet is asked to sign (`lib/domain/signing/`) |
| Data | `lib/data/` | Repositories over the API client generated from the OpenAPI spec (`lib/data/api/generated/`), plus the saved session |
| Services | `lib/services/` | `wallet/`: `WalletService`, `PrivyWalletService` (the embedded wallet, the default), `DevWalletService` (local key, debug builds and tests only), `WalletSwitch`, which remembers which one the user signed in with, and `FingerprintGate`, the hardware-checked fingerprint before every Privy signature. `tap/`: NFC card emulation, the NFC reader and the fingerprint vault. `push/`: Firebase Cloud Messaging |
| Features | `lib/features/` | One folder per screen group: auth, kyc, home, receive, scan, pay, history, add_money, p2p |

### Backend: `services/api` (TypeScript, Node 22)

This is a ports-and-adapters design. Core logic depends only on `domain/` and `ports/`. Anything that talks to the outside world lives in `adapters/`.

| Folder | Responsibility |
|---|---|
| `src/domain/` | Types and rules with no I/O: money in integer minor units, pricing, quotes, the payment state machine, users and KYC limits |
| `src/ports/` | Interfaces to the outside world: repositories, `KycProvider`, `RateProvider`, `PayoutProvider`, `OnrampProvider`, `SettlementGateway`, `TokenReader`, `QuoteSigner`, `PushSender` |
| `src/adapters/` | Implementations of the ports: Prisma repositories, mock KYC, Coinbase public rate feed (or a fixed rate), simulated PromptPay payout and Xendit payouts, simulated onramp and MoonPay, viem chain gateway, relayer, token reader and quote signer, FCM push |
| `src/lib/promptpay/` | EMVCo PromptPay parser and builder (pure functions, tested against `packages/fixtures`) |
| `src/lib/typed-data.ts` | EIP-712 types shared with the contracts: `Quote`, and USDC's `ReceiveWithAuthorization` and `TransferWithAuthorization` |
| `src/modules/` | HTTP features. Each has `routes.ts` (validation + HTTP) and `service.ts` (use case). Modules: `auth`, `kyc`, `quotes`, `payments`, `account`, `ops` (operator console), `onramp` (Add money), `p2p` (tap to pay), and `payouts` (`PayoutTracker` and the partner webhook) |
| `src/shared/` | Errors, zod schemas, request-user helper, rate limits, log redaction and error scrubbing, security headers |
| `src/config/` | Validated environment configuration |
| `src/workers/` | Background loops: `indexer` (reads chain events), `payout-worker` (pays out, then settles or refunds), `onramp-worker` (Add-money orders), `deposit-worker` (incoming USDC) and `p2p-worker` (tap-to-pay expiry and receipts) |
| `src/container.ts` | Composition root: builds adapters from config and wires them into services and workers |
| `src/app.ts`, `src/main.ts` | Fastify app factory and process entry point |
| `prisma/` | Database schema (Postgres) |

### Smart contract: `contracts/` (Solidity, Foundry)

- **`GlobalPaySettlement`:** receives USDC against backend-signed quotes and tracks each payment until it's settled or refunded. The interface is in `src/interfaces/IGlobalPaySettlement.sol`. The contract isn't upgradeable ([ADR 0006](adr/0006-immutable-settlement-contract.md)).
- **`IERC3009`:** the part of USDC's interface used for gasless, signature-based transfers.

### Shared test data: `packages/fixtures`

PromptPay QR test vectors, used by both the Dart and TypeScript parsers so they behave identically.

## Payment flow

```mermaid
sequenceDiagram
  autonumber
  actor U as User
  participant A as Flutter app
  participant W as Embedded wallet
  participant B as Backend
  participant C as GlobalPaySettlement
  participant T as USDC
  participant X as Payout partner

  U->>A: Scan PromptPay QR, enter THB amount
  A->>B: POST /quotes {qrPayload, fiatAmountMinor}
  B->>B: Check QR + CRC, KYC limits, rate + spread
  B-->>A: Signed quote + USDC authorization to sign
  A->>U: Show merchant, THB, USDC, rate, fee, 60s timer
  U->>A: Confirm
  A->>W: signTypedData(ReceiveWithAuthorization)
  W-->>A: Signature
  A->>B: POST /payments {quoteId, signature}
  B->>C: pay(quote, quoteSignature, auth) (relayer pays gas)
  C->>T: receiveWithAuthorization(payer to contract)
  C-->>B: PaymentReceived event (read by indexer)
  B->>X: createPayout(merchant, THB, idempotency key)
  alt payout succeeds (with a bank reference)
    X-->>B: succeeded
    B->>C: markSettled(quoteId), USDC to treasury
  else payout definitely fails
    X-->>B: failed
    B->>C: refund(quoteId), USDC back to payer
  else outcome unclear
    X-->>B: timeout or unknown
    B->>B: UNKNOWN: re-check with backoff, then an operator decides
  end
  A->>B: GET /payments/:id (polling)
  B-->>A: SETTLED or REFUNDED + explorer links
```

## State machines

**On-chain, per `quoteId`** (in `GlobalPaySettlement`):

```
None ──pay──▶ Paid ──markSettled──▶ Settled
                │
                └────refund───────▶ Refunded
```

**Off-chain payment** (`src/domain/payment.ts`, Prisma enum `PaymentStatus`):

```
SUBMITTED ──▶ PAID ──▶ PAYOUT_PENDING ──▶ SETTLED
    │                        │
    └──▶ FAILED              └──▶ REFUNDED
```

- `SUBMITTED`: the relayer has sent `pay()` (or is confirming whether it was sent).
- `FAILED`: no funds moved. Either the contract would reject it (found by simulation, so nothing was sent), the `pay()` transaction reverted, or it didn't land before the quote expired.
- `PAID`: the indexer saw `PaymentReceived` at the confirmation depth.
- `PAYOUT_PENDING`: the payout partner was asked to pay the merchant.
- `SETTLED` / `REFUNDED`: the `markSettled` / `refund` transaction is in a block.

On-chain events are the source of truth, and every step can be repeated safely ([ADR 0007](adr/0007-chain-is-the-source-of-truth.md)).

## Settlement loop

Three parts of the backend move a payment along. Each pass is safe to repeat after a crash.

| Part | Where | What it does |
|---|---|---|
| **Relayer** | `src/adapters/chain/relayer.ts` | Sends `pay`, `markSettled` and `refund` from the operator key. It simulates each call first: a revert becomes `TransactionRejectedError`, decoded to the contract's error name (e.g. `ERC20InsufficientBalance`), and nothing is sent. Calls are queued with a tracked nonce, re-read from the node when wrong. It signs locally, so after a timeout it can resend the same bytes safely. |
| **Indexer** | `src/workers/indexer.ts` | Every `INDEXER_POLL_MS`, reads `PaymentReceived` from its saved block cursor (`INDEXER_START_BLOCK` the first time) up to `INDEXER_CONFIRMATIONS` behind the head, in chunks of `INDEXER_MAX_BLOCK_RANGE` blocks (200 by default, to stay within the range limit that many public RPC endpoints enforce), and moves payments SUBMITTED → PAID once the event matches the stored quote (a mismatch is never paid out and goes to `/ops`). It also tracks a payment someone else relayed, since `pay()` is permissionless. It then reconciles SUBMITTED payments: a reverted `pay()` becomes FAILED, and so does one that didn't land within a minute after its quote expired, but only while `paymentOf` shows no payment. A FAILED payment whose quote turns out paid becomes PAID. |
| **Payout worker** | `src/workers/payout-worker.ts` | Every `PAYOUT_POLL_MS`: PAID → stores the payout and its idempotency key → PAYOUT_PENDING → asks the partner through `PayoutTracker` (looking the payout up before any re-create). Only a SUCCEEDED payout with a reference leads to `markSettled`, and only a definite FAILED to `refund`. UNKNOWN waits for the partner or an operator ([ADR 0008](adr/0008-payout-outcomes-and-reconciliation.md)). Before sending, it reads `paymentOf` and records a result that's already on-chain instead of sending again. |

`POST /payments` returns `202` with status SUBMITTED right after sending. The app polls `GET /payments/:id` until SETTLED, REFUNDED or FAILED. Each response links the transactions on `EXPLORER_URL`.

The payout partner is chosen by `PAYOUT_PROVIDER`:
- **`SimulatedPromptPayProvider`** keeps almost no state:
  - its reference encodes the idempotency key and start time;
  - a payout resolves after `PAYOUT_DELAY_MS`;
  - whether it fails, or stays unclear, depends only on the key and on `PAYOUT_FAILURE_RATE` / `PAYOUT_UNKNOWN_RATE`.
- **`XenditPayoutProvider`** calls Xendit's v2 payouts in the sandbox:
  - an `Idempotency-key` on every create;
  - lookup by `reference_id`;
  - a constant-time webhook token check.

  Timeouts and 5xx errors become UNKNOWN, never FAILED.

Partner webhooks (`POST /webhooks/payouts/:partner`) and the operator console (`/ops`) use the same `PayoutTracker` as the worker. A webhook only triggers a re-fetch from the partner. Quotes are refused up front when the rail can't pay the QR type (422 `merchant_not_supported`) or the partner's float is too low (503 `payouts_unavailable`).

## Add money and deposits

The onramp and deposit flow follows [ADR 0009](adr/0009-add-money-proved-on-chain.md).

1. `POST /onramp/orders` stores an order for the signed-in user's wallet and returns the partner's checkout. For MoonPay, that's a widget URL signed with HMAC-SHA256 over its query.
2. The app opens it in a Custom Tab.
3. The **onramp worker** (and MoonPay's signed webhooks, which only prompt it) asks the partner about the purchase.
4. "Completed" from the partner makes the order PENDING. It becomes COMPLETED once the delivering transfer is confirmed on-chain: to the right wallet, for the reported amount, and counted once.

Unpaid orders expire after an hour, but only once the partner confirms nothing was paid.

The **deposit watcher** reads USDC `Transfer` logs to users' wallets, in 200-block ranges from its cursor, and stores each transfer once. It skips refunds from the settlement contract. Locally, `SimulatedOnrampProvider` stands in for MoonPay: its checkout page mints mock USDC on anvil.

## Tap to pay

Tap to pay follows [ADR 0010](adr/0010-tap-to-pay.md).

```mermaid
sequenceDiagram
  autonumber
  participant R as Receiver's phone
  participant S as Payer's phone (card emulation)
  participant B as Backend
  participant T as USDC
  R->>B: POST /p2p/requests {amount}
  B-->>R: request + one-time challenge
  R->>S: NFC: SELECT GlobalPay AID, then the challenge
  S-->>R: device ID + P-256 signature (Keystore key)
  R->>B: POST /p2p/requests/:id/tap
  B->>B: verify signature, set payer, use up challenge
  B-->>S: push {requestId} (or the payer's screen polls)
  S->>B: GET authorization (TransferWithAuthorization)
  S->>S: fingerprint unlocks wallet key, sign
  S->>B: POST /approve {signature}
  B->>T: transferWithAuthorization (relayer pays gas)
  B-->>R: COMPLETED (polling, and a push)
```

## Signatures

Two signatures authorise every payment.

**1. Quote, signed by the backend's quote-signer key** (EIP-712, verified by the contract):

```
Domain: { name: "GlobalPay Settlement", version: "1", chainId, verifyingContract }

Quote(
  bytes32 quoteId,
  address payer,
  address token,
  uint256 tokenAmount,
  bytes3  fiatCurrency,
  uint256 fiatAmount,
  bytes32 merchantRefHash,
  uint64  expiresAt
)
```

**2. USDC `ReceiveWithAuthorization`, signed by the user's wallet** (EIP-3009):

```
ReceiveWithAuthorization(from = payer, to = settlement contract, value = tokenAmount,
                         validAfter, validBefore = expiresAt, nonce = quoteId)
```

- `nonce = quoteId` ties the user's authorisation to exactly one quote.
- `receiveWithAuthorization` requires the caller to be the recipient (the contract), so nobody can front-run the transfer.
- A quote is valid while `block.timestamp < expiresAt`, the same rule USDC applies to `validBefore`. With `validBefore = expiresAt`, both signatures expire at the same second.
- The USDC EIP-712 domain (`name`, `version`) is read from the chain, never hardcoded. It differs between networks, for example a testnet and mainnet.
- `POST /quotes` returns both: the signed quote, and the `ReceiveWithAuthorization` as complete `eth_signTypedData_v4` data for the wallet to sign unchanged.
- The backend's encoding is pinned by a test: its digest and signature must equal what `GlobalPaySettlement.hashQuote` produces on anvil.

## Sign-in

Sign-In with Ethereum (EIP-4361), then a bearer token:

1. `POST /auth/nonce {address}`: the server stores a one-time nonce for that address (5 minutes) and returns the full message to sign.
2. The wallet signs the message (`personal_sign`).
3. `POST /auth/verify {message, signature}`: the server checks, in order:
   1. the message's domain (`SIWE_DOMAIN`), URI, chain ID and expiry;
   2. the signature;
   3. the nonce, consumed atomically: it must be unused, unexpired, and issued to the same address.
4. On success the server creates the user on first sign-in and returns a JWT (HS256, `JWT_TTL_SECONDS`, 24 hours by default) with the user ID and wallet.

An auth hook checks the `Authorization: Bearer` header on every request. Protected routes reject anonymous requests with `401`.

The signature check is offline, which covers ordinary wallets (EOAs), including embedded wallets. Smart-contract wallets would need an on-chain ERC-1271 check.

## Quotes and pricing

`POST /quotes {payer, qrPayload, fiatAmountMinor?}` runs these steps:

1. **Parse the QR**, with the checks and error codes in `packages/fixtures`. With `MERCHANT_QR_ONLY`, personal QRs are refused.
2. **Amount:** a dynamic QR fixes it; for a static QR the app sends `fiatAmountMinor`.
3. **Payer:** must be the signed-in wallet.
4. **Limits:** KYC must be approved, and the amount must fit the tier's per-payment limit and the rolling 24-hour limit. Failed and refunded payments don't count toward the 24 hours. Iteration 4 checks again when the payment is submitted.
5. **Price:** the mid-market rate, plus the spread:

   ```
   tokenAmount = ceil( fiat / rate × (1 + SPREAD_BPS / 10000) )
   ```

   It's exact integer maths with one division, rounded up, so GlobalPay never receives less than it pays the merchant. `SPREAD_BPS` defaults to 100 (1%). The demo rate comes from Coinbase's public feed (cached for 30 seconds); production uses the exchange partner's quote.
6. **Sign and store:** a random `quoteId`, and an expiry `QUOTE_TTL_SECONDS` ahead (60 s by default) on a whole second. `merchantRefHash` is `keccak256("promptpay:<targetType>:<targetId>")`. It names the payee, while the raw QR stays in the database for the payout.

## Keys and roles

| Key / role | Held by | Can | Cannot |
|---|---|---|---|
| Admin (`DEFAULT_ADMIN_ROLE`) | Deployer on testnet; multisig in production | Grant and revoke roles, set treasury, allowlist tokens, unpause | Move a payment directly |
| Quote signer (`QUOTE_SIGNER_ROLE`) | Backend (KMS in production) | Sign quotes | Move funds: every quote still needs the user's USDC authorisation |
| Operator (`OPERATOR_ROLE`) | Backend relayer | Call `markSettled` and `refund`; pay gas | Send USDC anywhere except the treasury or back to the payer |
| Pauser (`PAUSER_ROLE`) | Operations | Pause new payments | Unpause, or move funds |
| Treasury | Company wallet (multisig in production) | Receive settled USDC | — |
| User wallet | Embedded wallet provider, controlled by the user | Authorise exactly one payment per quote | — |

`pay()` is permissionless. The relayer usually submits it, but anyone holding a valid quote and user signature could. This leaves room to support external wallets later.

## Data model (Prisma)

| Model | Purpose |
|---|---|
| `User` | Wallet address (lowercase), created at first sign-in |
| `KycRecord` | Provider, tier, status |
| `SiweNonce` | One-time nonces for Sign-In with Ethereum |
| `Quote` | Signed quote, raw QR payload, rate, spread, expiry |
| `Payment` | Lifecycle status, transaction hashes (`pay`, `settle`, `refund`), and why it failed or was refunded |
| `Payout` | Status (PENDING, SUCCEEDED, FAILED, UNKNOWN, REVERSED), idempotency key, partner ID and bank reference, attempts, next check, last error |
| `PayoutEvent` | Every partner answer and webhook, for audit |
| `OpsAction` | Operator actions: who, what, why |
| `OnrampOrder` | Add-money order: amount, wallet, status, partner purchase, and the delivering transfer (unique per transaction and log) |
| `Deposit` | USDC that arrived in a user's wallet from outside, once per transfer |
| `Device` | A phone's hardware P-256 public key and push token, for tap to pay |
| `PaymentRequest` | A person-to-person request: amount, the receiver's name snapshot, one-time challenge and EIP-3009 nonce, the identified payer, status, transfer hash |
| `IndexerCursor` | Last processed block per contract and chain |

All money is stored as integers in minor units: USDC base units (6 decimals) and THB satang (2 decimals). Exchange rates are fixed-point integers scaled by 1e8 (`rateE8`).

## HTTP API

| Method | Path | Purpose | Iteration |
|---|---|---|---|
| GET | `/health` | Liveness | 1 ✅ |
| POST | `/auth/nonce` | Get a Sign-In with Ethereum (SIWE) nonce and message | 3 ✅ |
| POST | `/auth/verify` | Verify a SIWE signature and return a JWT | 3 ✅ |
| POST | `/kyc/start` | Start KYC (mock) | 3 ✅ |
| GET | `/kyc/status` | KYC tier, status and limits | 3 ✅ |
| POST | `/quotes` | Quote a PromptPay QR payment | 3 ✅ |
| POST | `/payments` | Submit a signed authorisation; returns 202 SUBMITTED | 4 ✅ |
| GET | `/payments/:id` | Payment status and transaction links | 4 ✅ |
| GET | `/me/balance` | USDC balance, read from the chain | 4 ✅ |
| GET | `/me/payments` | Payment history, newest first | 4 ✅ |
| GET | `/docs`, `/docs/json` | OpenAPI docs and spec | 3 ✅ |
| POST | `/webhooks/payouts/:partner` | Partner webhooks (not in the app's spec) | 6 ✅ |
| GET, POST | `/ops`, `/ops/api/*` | Operator console, with `OPS_API_TOKEN` (not in the app's spec) | 6 ✅ |
| POST, GET | `/onramp/orders`, `/onramp/orders/:id` | Add money: start an order (signed checkout URL), follow it | 8 ✅ |
| GET | `/me/deposits` | Incoming USDC, linked to Add-money orders | 8 ✅ |
| POST | `/webhooks/onramp/:partner` | MoonPay webhooks (not in the app's spec) | 8 ✅ |
| PUT, POST, DELETE | `/me/profile`, `/devices`, `/devices/:id` | Your name; register or revoke a phone for tap to pay | 9 ✅ |
| POST, GET | `/p2p/requests`, `/p2p/requests/:id/{tap,claim,authorization,approve,decline,cancel}`, `/p2p/incoming` | Tap to pay | 9 ✅ |

Each route declares zod schemas. The same schemas validate requests, shape responses, and generate the OpenAPI spec. Every operation has an `operationId`, and the main schemas have names (`QuoteResponse`, `Payment`, …), so generated clients get readable methods and classes.

The spec is committed at [`packages/openapi/openapi.json`](../packages/openapi/openapi.json) (`npm run openapi` rewrites it). A backend test fails if it differs from the routes. The app's Dart client is generated from that file with `swagger_parser` (see [apps/mobile/README.md](../apps/mobile/README.md)).

Errors are `{ "error": "<code>", "message": "…" }` with a stable code, for example `invalid_qr` (422), `kyc_required` (403), `daily_limit_exceeded` (422) or `rate_unavailable` (503).

## Security and compliance controls in the design

The full [threat model](security.md) lists each threat with its control or remaining gap. Keys are replaced with the [key rotation runbook](runbooks/key-rotation.md), and the [launch checklist](launch-checklist.md) says what must be true before real money.

- **No custody before payment:** funds stay in the user's own wallet until they authorise a specific quote.
- **Short quotes:** quotes expire after 60 seconds (`QUOTE_TTL_SECONDS`). The contract and USDC both enforce the expiry.
- **No replay:** each `quoteId` can be used once, enforced by both the contract state and the USDC nonce.
- **Merchant-only QRs:** a policy flag (`MERCHANT_QR_ONLY`), on in production, stops payments to personal accounts.
- **KYC-based limits:** per-payment and per-day limits by tier (`src/domain/user.ts`).
- **Emergency stop:** `pause()` stops new payments. Settling and refunding still work, so in-flight funds can always be resolved. Only the admin can unpause ([ADR 0006](adr/0006-immutable-settlement-contract.md)).
- **Received-amount check:** `pay` reverts with `UnexpectedTokenTransfer` unless the contract received exactly the quoted amount.
- **Exact money maths:** amounts are integers everywhere and never floating point, and token amounts round up. Even the rate feed's decimal strings are parsed without floats.
- **No sign-in replay:** each sign-in nonce is bound to one address and consumed atomically, after the signature is checked, so nobody can use up another wallet's nonce.
- **Payout safety:** an idempotency key stored before calling the partner, lookup before any retry, settle only with a reference, refund only on a definite failure, webhooks re-fetched before use ([ADR 0008](adr/0008-payout-outcomes-and-reconciliation.md)).
- **Operator actions are constrained and audited:** a separate token, allowed only from UNKNOWN, partner re-checked first, a cooling-off period before refunds, every action logged.
- **Testnet keys only:** keys live in a gitignored `.env` and are never committed. The Xendit sandbox script refuses live keys, and `PAYOUT_TEST_DESTINATIONS` is refused in production.
- **Hardened API:** per-route rate limits, a body size limit, security headers, secrets redacted from logs, errors scrubbed of personal data, and production refusing local, test and sandbox settings ([services/api/README.md](../services/api/README.md#hardening)).
- **The app checks what it signs:** before any signature, the typed data must match the payment on screen and the app's own settings (chain, USDC, recipient, amount, nonce), so a compromised backend can't get a different transfer signed.

## Configuration

- Backend: `services/api/.env.example`.
- Contracts: `contracts/.env.example`.
- Mobile app: `--dart-define` values (`API_BASE_URL`, `CHAIN_ID`, `SETTLEMENT_ADDRESS`, `PRIVY_APP_ID`, `PRIVY_CLIENT_ID`, `FIREBASE_*`, and `DEV_WALLET_PRIVATE_KEY` for local chains in debug builds), so the app ships no secrets. Release builds need an https `API_BASE_URL` ([apps/mobile/README.md](../apps/mobile/README.md)).

Design decisions are recorded in [`docs/adr/`](adr/).
