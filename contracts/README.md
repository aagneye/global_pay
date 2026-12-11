# contracts

Solidity contracts for GlobalPay, built with [Foundry](https://getfoundry.sh/). They are plain EVM Solidity, so they deploy to any EVM chain that has an EIP-3009 USDC token.

**Status:** iteration 2 is complete.
- `GlobalPaySettlement` is implemented and tested: 47 tests in all (including fuzzing and the mock USDC's own tests), with 100% line and branch coverage of the contract.
- Deploy scripts are tested on a local chain (anvil).
- `Deploy.s.sol` deploys from `.env` to the chain of your choice; see [Deploying to a testnet](#deploying-to-a-testnet).

## Layout

```
src/
  GlobalPaySettlement.sol      settlement contract
  interfaces/
    IGlobalPaySettlement.sol   quote, payment states, events, errors
    IERC3009.sol               USDC transfer-with-authorization (gasless payments)
test/
  GlobalPaySettlement.t.sol    unit + fuzz tests
  DeployLocal.t.sol            checks the local deploy script's wiring
  mocks/
    MockUSDC3009.sol           USDC stand-in (6 decimals, EIP-3009, domain "USDC" v"2")
    MockUSDC3009.t.sol         tests for the mock itself
    NoopToken3009.sol          broken token, used to test the received-amount check
script/
  Deploy.s.sol                 deploy from .env to any EVM chain
  DeployLocal.s.sol            deploy mock USDC + settlement to anvil
lib/                           forge-std v1.17.0, OpenZeppelin v5.1.0 (git submodules; the last release without the Cancun-only mcopy opcode)
```

## How it works

1. The backend signs an EIP-712 `Quote`.
2. The user's wallet signs a USDC `ReceiveWithAuthorization` with `nonce = quoteId` and `validBefore = expiresAt`.
3. Anyone can submit `pay()`. Normally the backend relayer does it and pays the gas. The contract:
   - checks the quote;
   - records the payment as `Paid`;
   - pulls the USDC;
   - checks it received exactly the quoted amount.
4. After the off-chain baht payout, the operator calls either:
   - `markSettled()`, which sends the USDC to the treasury; or
   - `refund()`, which sends the USDC back to the payer.

| Role | Can |
|---|---|
| `DEFAULT_ADMIN_ROLE` | Grant and revoke roles, set treasury, allowlist tokens, **unpause** |
| `QUOTE_SIGNER_ROLE` | Sign quotes that `pay` accepts |
| `OPERATOR_ROLE` | `markSettled`, `refund` |
| `PAUSER_ROLE` | `pause` (blocks new payments only; settle and refund keep working) |

A quote is valid while `block.timestamp < expiresAt`, the same rule USDC uses for `validBefore`. Full details are in [`docs/architecture.md`](../docs/architecture.md). The design decisions are in [ADR 0002](../docs/adr/0002-usdc-eip3009-gasless.md) and [ADR 0006](../docs/adr/0006-immutable-settlement-contract.md).

## Commands

After cloning, fetch the libraries. Don't add `--recursive`; OpenZeppelin's own test dependencies aren't needed.

```bash
git submodule update --init
```

```bash
forge build
forge test
forge coverage --report summary --no-match-coverage "(test|script)/"
forge fmt --check
forge lint
```

On Windows, if `forge --version` doesn't print Foundry, another `forge` is shadowing it. See [docs/setup.md](../docs/setup.md).

## Local chain (anvil)

Start `anvil` in one terminal, then in another:

```bash
forge script script/DeployLocal.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

On a fresh anvil this deploys to fixed addresses: `MockUSDC3009` at `0x5FbDB2315678afecb367f032d93F642f64180aa3` and `GlobalPaySettlement` at `0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512`.

Roles use anvil's default test accounts. Their keys are public, so use them on the local chain only.

| Anvil account | Used as |
|---|---|
| #0 | Deployer, admin, pauser |
| #1 | Treasury |
| #2 | Quote signer (backend `QUOTE_SIGNER_PRIVATE_KEY`) |
| #3 | Operator (backend `RELAYER_PRIVATE_KEY`) |
| #4 | Test payer, funded with 10,000 test USDC |

## Deploying to a testnet

`Deploy.s.sol` reads its settings from `contracts/.env`. Copy [`.env.example`](.env.example) to `.env` and fill in **testnet keys only**:

- `RPC_URL`: the JSON-RPC endpoint of the chain.
- `DEPLOYER_PRIVATE_KEY`: becomes the admin. Fund it with the chain's gas token.
- `QUOTE_SIGNER_ADDRESS`, `OPERATOR_ADDRESS`, `PAUSER_ADDRESS`, `TREASURY_ADDRESS`: the addresses that get the roles above.
- `USDC_ADDRESS`: the USDC token (it must implement EIP-3009) that the contract will accept.

The contracts are compiled for the **Shanghai** EVM (`evm_version = "shanghai"` in `foundry.toml`) and use OpenZeppelin v5.1.0, because the Aevum testnet rejects the Cancun-only opcodes `MCOPY`, `TSTORE` and `BLOBHASH`. `forge build` fails on any library that needs them.

Then load the file into your shell and deploy:

```bash
set -a && . ./.env && set +a
forge script script/Deploy.s.sol --rpc-url "$RPC_URL" --broadcast
```

Move the admin role to a multisig before any mainnet use ([key rotation runbook](../docs/runbooks/key-rotation.md#admin-move-it-to-a-multisig)).
