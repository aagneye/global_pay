import { defineChain } from 'viem';

/**
 * The Aevum testnet (QDay): an EVM-compatible, post-quantum chain, chain ID 44005.
 * Its EVM level is Shanghai: the Cancun opcodes MCOPY, TSTORE and BLOBHASH are invalid there, so the contracts
 * are compiled with `evm_version = "shanghai"` (contracts/foundry.toml).
 */
export const aevumTestnet = defineChain({
  id: 44005,
  name: 'QDay Aevum Testnet',
  nativeCurrency: { name: 'tQDAY', symbol: 'tQDAY', decimals: 18 },
  rpcUrls: { default: { http: ['https://rpc-test.qday.info'] } },
  blockExplorers: { default: { name: 'Aevum Explorer', url: 'https://explorer-test.qday.info' } },
});

/**
 * tUSD8, the Aevum testnet's test stablecoin: the busiest of the contracts named tUSD8. It is a USDC-style
 * proxy (name "tUSD8", version "2", 6 decimals) that supports EIP-3009 and permit, and its EIP-712 domain matches
 * chain 44005. Anyone can deploy a token with the same name, so confirm the address against the QDay starter kit.
 */
export const TUSD8_ADDRESS = '0x456569838f1d43009A91ebA4263147Afd7233483' as const;
export const TUSD8_DECIMALS = 6;
