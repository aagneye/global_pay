# Running GlobalPay on the Aevum testnet

This is the runbook for the Aevum Builder Challenge entry: deploy the settlement contract to the Aevum testnet (QDay's EVM-compatible, post-quantum chain), point the backend and app at it, and pay with the test stablecoin tUSD8. **Testnet keys only.** Nothing here touches real money.

All commands run from `services/api` unless stated otherwise. You need Node 22, Foundry ([setup](setup.md#4-contracts-contracts)) and, for the contract libraries, `git submodule update --init`.

## The network and the token

| | |
|---|---|
| Network | QDay Aevum testnet, chain ID `44005` |
| RPC | `https://rpc-test.qday.info` |
| Explorer | `https://explorer-test.qday.info` |
| Gas token | tQDAY (18 decimals); gas price is 1 gwei |
| EVM level | Shanghai: `PUSH0` works, `MCOPY`, `TSTORE` and `BLOBHASH` are invalid opcodes. The contracts are compiled with `evm_version = "shanghai"` and OpenZeppelin v5.1.0 for this reason |
| Stablecoin | tUSD8 at `0x456569838f1d43009A91ebA4263147Afd7233483`: a USDC-style proxy, name `tUSD8`, version `2`, 6 decimals, with EIP-3009 and permit. Its EIP-712 domain separator matches chain 44005 and that address |

Anyone can deploy a token named tUSD8. The address above is the busiest one (over 1,600 holders) and behaves like USDC, but **confirm it against the QDay starter kit** before relying on it. To use another token, run `npm run testnet -- init --token 0x…`.

## 1. Make the keys

```bash
npm run testnet -- init
```

This creates two gitignored files:

| File | Holds |
|---|---|
| `contracts/.env` | deployer key (admin and pauser), role addresses, treasury key |
| `services/api/.env.testnet` | quote signer and relayer keys, JWT secret, operator token, test payer key |

It prints the addresses, never the keys, and it refuses to overwrite either file.

## 2. Fund the addresses

| Address | Needs | Where |
|---|---|---|
| Deployer | ~0.05 tQDAY | [faucet.qday.info](https://faucet.qday.info/en), tQDAY tab: 5 tQDAY per 24 h, needs a connected wallet |
| Relayer | ~0.2 tQDAY (it pays the gas for every payment) | same |
| Test payer | a few tUSD8; **no tQDAY**: payments are gasless | same page, tUSD8 tab: **1 tUSD8 per 24 h**, only to an address that holds ETH, USDT or USDC on Ethereum mainnet, so claim to your own wallet and forward it |

Check with:

```bash
npm run testnet -- status
```

It shows balances, the token's decimals, the deployment and its roles, and what to do next. The faucet limits are why the demo payments are small (50 INR is about 0.6 tUSD8).

## 3. Deploy

```bash
cd ../../contracts
set -a && . ./.env && set +a
forge script script/Deploy.s.sol --rpc-url "$RPC_URL" --broadcast
cd ../services/api
npm run testnet -- record
```

- `forge` deploys `GlobalPaySettlement`, grants the roles and allows tUSD8. A deployment costs about 2.4M gas (a fraction of a tQDAY).
- Its broadcast record (`contracts/broadcast/Deploy.s.sol/44005/`) is committed as the deployment record.
- `record` copies the contract address and deployment block into `.env.testnet` (`SETTLEMENT_ADDRESS`, `INDEXER_START_BLOCK`). Then `npm run testnet -- status` should show every check ticked.

## 4. Run the backend

You need a Postgres for `DATABASE_URL` in `.env.testnet`: the root `docker-compose.yml` (`docker compose up -d postgres`), or `npx prisma dev` (see [setup](setup.md#2-database)). Then:

```bash
set -a && . ./.env.testnet && set +a && npx prisma migrate deploy
npm run dev:testnet
```

Pay as the test payer, through the running API:

```bash
npm run testnet -- pay          # 50 rupees to a UPI QR (a made-up merchant)
npm run testnet -- pay 30 --thb # 30 baht to a PromptPay QR
```

It follows the payment until it settles and prints the explorer links. A UPI payment goes: quote in rupees → the payer signs an EIP-3009 authorization → the relayer calls `pay()` → the indexer sees `PaymentReceived` → the simulated UPI partner pays the merchant (it returns a 12-digit UTR) → the operator calls `markSettled`.

**Exercise the other outcomes:**
- **A refund:** set `PAYOUT_FAILURE_RATE=1`, restart, pay again.
- **An unclear payout:** set `PAYOUT_UNKNOWN_RATE=1`. It shows on the operator page at `http://localhost:3000/ops` (token: `OPS_API_TOKEN` in `.env.testnet`), where you can mark it paid.

## 5. The app

See [apps/mobile](../apps/mobile/README.md#build-for-the-aevum-testnet) for the exact `flutter run` command. In short: chain `44005`, `TOKEN_SYMBOL=tUSD8`, `SETTLEMENT_ADDRESS` from the table below and the test payer's key as the dev wallet. The emulator has no NFC, so the card key uses a demo card. "Add money" is hidden, because the card on-ramp can't deliver tokens on Aevum.

## Deployed on the Aevum testnet

**Not deployed yet.** The deployment needs a little tQDAY for gas, and the faucet only pays wallets that hold ETH, USDT or USDC on Ethereum mainnet. This section is filled in with the contract address and the transaction links as soon as the deployment and a first payment exist. The deploy was rehearsed against the live chain without sending anything: the constructor runs on Aevum and costs about 2.4M gas.

| | |
|---|---|
| Stablecoin (tUSD8) | `0x456569838f1d43009A91ebA4263147Afd7233483` |
| GlobalPaySettlement | not deployed yet |

## Known constraints

- The payout partners (UPI, PromptPay), KYC and the exchange rate spread are simulated or demo-grade: nothing here moves real money.
- Test funds are scarce: 1 tUSD8 a day from the faucet.
- The simulated card on-ramp only delivers on a local chain, so Add money does not work on Aevum.
- Signing keys are secp256k1 and the quote signature is ECDSA. A post-quantum signature scheme is roadmap, not part of this entry.
- Aevum's ERC-4337 paymaster, smart accounts and agent wallets (session keys with spend limits) are live on its testnet but not used here yet: see [ADR 0011](adr/0011-aevum-testnet.md).
