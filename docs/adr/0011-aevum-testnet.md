# ADR 0011: The Aevum testnet for the Q-Day entry

- **Status:** Accepted
- **Date:** 2026-12-09

## Context

The Aevum Builder Challenge asks for a stablecoin payment flow on the Aevum testnet (QDay's EVM-compatible, post-quantum chain, chain ID 44005) using its test stablecoin, tUSD8. GlobalPay's settlement path already runs on any EVM chain: a Solidity contract, viem on the backend, and a gasless EIP-3009 payment ([ADR 0002](0002-usdc-eip3009-gasless.md)).

Two facts about Aevum were checked directly on the live testnet before choosing how to port:

- **tUSD8 is a USDC-style token.** The busiest contract named tUSD8 is an upgradeable proxy with the name `tUSD8`, version `2`, 6 decimals, `receiveWithAuthorization` (EIP-3009) and `permit`. Its `DOMAIN_SEPARATOR()` equals the EIP-712 domain computed for chain 44005 and the proxy address. Anyone can deploy a token with the same name, so the address is configuration and must be confirmed against the QDay starter kit.
- **Aevum runs a Shanghai-level EVM.** `PUSH0`, `BASEFEE` and `CHAINID` work. `MCOPY`, `TSTORE` and `BLOBHASH` are invalid opcodes.

## Decision

- Keep the EVM rail and make Aevum its target: `CHAIN_ID=44005`, the Aevum RPC and explorer, and tUSD8 as the accepted token (`USDC_ADDRESS` names the stablecoin, whichever it is).
- No contract logic changes. `GlobalPaySettlement.pay()` still pulls tokens with `receiveWithAuthorization`.
- Compile with `evm_version = "shanghai"` and pin OpenZeppelin v5.1.0, the newest release without `mcopy`.
- Remove the other chains' code and tooling, so the repository describes one chain.

## Alternatives considered

- **EIP-2612 `permit` instead of EIP-3009:** tUSD8 supports it, but a permit isn't bound to one quote. Not needed.
- **ERC-4337 smart accounts with Aevum's stablecoin paymaster, and agent wallets with session keys:** live on the Aevum testnet and a good fit for spend limits. Larger change and more moving parts; left for later.
- **Deploying our own test stablecoin:** would work, but the challenge is about tUSD8.

## Consequences

- Test funds are scarce: the tUSD8 faucet gives 1 token per day, so demo payments are small (about 50 INR).
- The "Add money" (card on-ramp) flow does not work on Aevum: the simulated provider only delivers on a local chain, and MoonPay doesn't serve it.
- Aevum's mainnet is scheduled for 2027. Production use would need a new decision, plus the licensing and compliance work already listed in the launch checklist.
- Signing keys are still secp256k1 (EVM) and the quote signature is ECDSA. A post-quantum signature scheme is a roadmap item, not part of this entry.
