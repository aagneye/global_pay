import { describe, expect, it } from 'vitest';
import { TUSD8_ADDRESS, TUSD8_DECIMALS, aevumTestnet } from '../src/config/chains.js';
import { parsePromptPayQr } from '../src/lib/promptpay/parse.js';
import { parseUpiQr } from '../src/lib/upi/parse.js';
import { PATHS, demoQr, readDeployment, setEnvValue } from '../scripts/testnet.js';

describe('testnet script', () => {
  it('sets a value in place, leaving comments and commented-out lines alone', () => {
    const text = '# Keys\n# RELAYER_PRIVATE_KEY=0xlocal\nRELAYER_PRIVATE_KEY=\nCHAIN_ID=44005\n';
    expect(setEnvValue(text, 'RELAYER_PRIVATE_KEY', '0xabc')).toBe(
      '# Keys\n# RELAYER_PRIVATE_KEY=0xlocal\nRELAYER_PRIVATE_KEY=0xabc\nCHAIN_ID=44005\n',
    );
  });

  it('appends a missing value, with an optional comment', () => {
    expect(setEnvValue('A=1', 'B', '2', 'Why B')).toBe('A=1\n\n# Why B\nB=2\n');
    expect(setEnvValue('A=1\n', 'B', '2')).toBe('A=1\nB=2\n');
  });

  it('reads the settlement address and block from a broadcast record', () => {
    const record = {
      transactions: [
        { transactionType: 'CREATE', contractName: 'GlobalPaySettlement', contractAddress: '0xe7f1725e7734ce288f8367e1bb143e90bb3f0512', hash: '0x01' },
        { transactionType: 'CALL', contractName: 'GlobalPaySettlement', hash: '0x02' },
      ],
      receipts: [
        { transactionHash: '0x02', blockNumber: '0x10' },
        { transactionHash: '0x01', blockNumber: '0x50a8f2c' },
      ],
    };
    expect(readDeployment(record)).toEqual({ address: '0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512', block: 0x50a8f2cn });
    expect(() => readDeployment({ transactions: [] })).toThrow(/No GlobalPaySettlement/);
    expect(() => readDeployment({ transactions: record.transactions, receipts: [] })).toThrow(/no receipt/);
  });

  it('targets the Aevum testnet: chain 44005, tQDAY gas, its RPC and explorer', () => {
    expect(aevumTestnet.id).toBe(44005);
    expect(aevumTestnet.nativeCurrency).toMatchObject({ symbol: 'tQDAY', decimals: 18 });
    expect(aevumTestnet.rpcUrls.default.http[0]).toBe('https://rpc-test.qday.info');
    expect(aevumTestnet.blockExplorers.default.url).toBe('https://explorer-test.qday.info');
    // The deploy script writes its record under the chain id.
    expect(PATHS.broadcast.replaceAll('\\', '/')).toContain('/broadcast/Deploy.s.sol/44005/run-latest.json');
  });

  it('knows tUSD8: a 6-decimal token at a checksummed address', () => {
    expect(TUSD8_DECIMALS).toBe(6);
    expect(TUSD8_ADDRESS).toMatch(/^0x[0-9a-fA-F]{40}$/);
  });

  it('builds a UPI demo QR that the backend parses back, in rupees', () => {
    const qr = parseUpiQr(demoQr('INR', 50_000n, 'GP123'));
    expect(qr).toMatchObject({ kind: 'upi', vpa: 'meera.chai@demo', name: 'Meera Chai' });
    expect(qr.amount).toEqual({ currency: 'INR', minor: 50_000n });
  });

  it('builds a PromptPay demo QR in baht with --thb', () => {
    const qr = parsePromptPayQr(demoQr('THB', 10_000n, 'ignored'));
    expect(qr.amount).toEqual({ currency: 'THB', minor: 10_000n });
    expect(qr.kind).toBe('merchant');
  });
});
