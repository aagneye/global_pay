import type { Hex } from 'viem';
import { generatePrivateKey } from 'viem/accounts';
import { afterEach, describe, expect, it } from 'vitest';
import { buildPromptPayQr } from '../src/lib/promptpay/build.js';
import { ChainUnavailableError } from '../src/ports/settlement-gateway.js';
import { ANVIL } from './support/anvil.js';
import {
  type TestApp,
  buildTestApp,
  createQuote,
  signAuthorization,
  signInVerified,
  submitPayment,
} from './support/app.js';
import { seedPayment } from './support/memory-repositories.js';

const PAYER_KEY = ANVIL.accounts.payer.privateKey;
const qr = buildPromptPayQr({
  kind: 'merchant',
  targetType: 'biller',
  targetId: '099999999999901',
  amount: { currency: 'THB', minor: 100_00n },
});

let testApp: TestApp | undefined;

afterEach(async () => {
  await testApp?.app.close();
  testApp = undefined;
});

async function setup(env: Record<string, string> = {}) {
  testApp = await buildTestApp({
    env: { INDEXER_CONFIRMATIONS: '0', PAYOUT_DELAY_MS: '0', PAYOUT_FAILURE_RATE: '0', EXPLORER_URL: 'https://explorer.test', ...env },
  });
  const { app, chain, container, repos } = testApp;
  const session = await signInVerified(app, PAYER_KEY);
  const quote = () => createQuote(app, session, qr);
  const status = (id: string) => repos.state.payments.get(id)?.status;
  return { app, chain, container, repos, session, quote, status };
}

describe('payments: authorisation edge cases', () => {
  it('relays once when the same quote is submitted twice at the same time', async () => {
    const { app, chain, repos, session, quote } = await setup();
    const q = await quote();
    const signature = await signAuthorization(PAYER_KEY, q);

    const [a, b] = await Promise.all([submitPayment(app, session, q, signature), submitPayment(app, session, q, signature)]);
    expect(a.statusCode).toBe(202);
    expect(b.statusCode).toBe(202);
    expect(b.json().id).toBe(a.json().id);
    expect(chain.sent.filter((s) => s.functionName === 'pay')).toHaveLength(1);
    expect(repos.state.payments.size).toBe(1);
  });

  it("refuses an authorisation signed for one quote when it is sent for another (the quote ID is the nonce)", async () => {
    const { app, chain, repos, session, quote } = await setup();
    const first = await quote();
    const second = await quote();
    const forFirst = await signAuthorization(PAYER_KEY, first);

    const response = await submitPayment(app, session, second, forFirst);
    expect(response.statusCode).toBe(422);
    expect(response.json()).toMatchObject({ error: 'invalid_authorization' });
    expect(chain.sent).toEqual([]);
    expect(repos.state.payments.size).toBe(0);
  });

  it('refuses every tampered authorisation over HTTP, with nothing relayed and no payment stored', async () => {
    const { app, chain, repos, session, quote } = await setup();
    const q = await quote();
    const good = await signAuthorization(PAYER_KEY, q);
    const stranger = await signAuthorization(generatePrivateKey(), q);
    const cases: [string, Hex, Record<string, string>][] = [
      ['a later validBefore', good, { validBefore: String(q.quote.expiresAt + 3600) }],
      ['a different validAfter', good, { validAfter: '1' }],
      ['another signer', stranger, {}],
      ['a signature that is not a signature', '0x1234', {}],
      ['a zero signature', `0x${'00'.repeat(65)}`, {}],
    ];

    for (const [name, signature, overrides] of cases) {
      const response = await submitPayment(app, session, q, signature, overrides);
      expect(response.statusCode, name).toBe(422);
      expect(response.json().error, name).toBe('invalid_authorization');
    }
    expect(chain.sent).toEqual([]);
    expect(repos.state.payments.size).toBe(0);

    // The untouched authorisation still pays: the refusals left nothing behind.
    expect((await submitPayment(app, session, q, good)).statusCode).toBe(202);
  });

  it('answers 400 when the authorisation fields are missing', async () => {
    const { app, session, quote } = await setup();
    const q = await quote();
    const response = await app.inject({ method: 'POST', url: '/payments', headers: session.auth, payload: { quoteId: q.quote.quoteId } });
    expect(response.statusCode).toBe(400);
    expect(response.json().error).toBe('invalid_request');
  });
});

describe('payments: other users', () => {
  it("hides one user's payment from another: GET /payments/{id} is 404 and their history is empty", async () => {
    const { app, session, quote } = await setup();
    const q = await quote();
    const { id } = (await submitPayment(app, session, q, await signAuthorization(PAYER_KEY, q))).json<{ id: string }>();
    const other = await signInVerified(app, generatePrivateKey());

    const peek = await app.inject({ method: 'GET', url: `/payments/${id}`, headers: other.auth });
    expect(peek.statusCode).toBe(404);
    expect(peek.json().error).toBe('payment_not_found');
    const history = await app.inject({ method: 'GET', url: '/me/payments', headers: other.auth });
    expect(history.json().payments).toEqual([]);
    const missing = await app.inject({ method: 'GET', url: '/payments/payment_does_not_exist', headers: other.auth });
    expect(missing.statusCode).toBe(404);
  });

  it('needs a signed-in user to read a payment or the history', async () => {
    const { app } = await setup();
    expect((await app.inject({ method: 'GET', url: '/payments/payment_1' })).statusCode).toBe(401);
    expect((await app.inject({ method: 'GET', url: '/me/payments' })).statusCode).toBe(401);
  });
});

describe('payments: GET /me/payments', () => {
  it("lists only the user's own payments, newest first, capped at the last 50", async () => {
    const { app, repos, session } = await setup();
    const base = Date.now() - 1_000_000;
    const seeded = Array.from({ length: 53 }, (_, i) =>
      seedPayment(repos, { userId: session.userId, fiatMinor: 100_00n + BigInt(i), status: 'SETTLED', createdAt: new Date(base + i * 1_000) }),
    );
    seedPayment(repos, { userId: 'someone-else', fiatMinor: 1n, status: 'SETTLED', createdAt: new Date() });

    const response = await app.inject({ method: 'GET', url: '/me/payments', headers: session.auth });
    expect(response.statusCode).toBe(200);
    const ids = response.json<{ payments: { id: string }[] }>().payments.map((p) => p.id);
    expect(ids).toHaveLength(50);
    expect(ids).toEqual(seeded.slice(3).reverse().map((p) => p.id));
  });
});

describe('payments: the relayer failing', () => {
  it('fails the payment, with a 503, when the node is unreachable before anything is sent; a retry returns it FAILED', async () => {
    const { chain, session, app, quote, status, repos } = await setup();
    const q = await quote();
    const signature = await signAuthorization(PAYER_KEY, q);
    chain.failNextWrite = new ChainUnavailableError('connect ECONNREFUSED 127.0.0.1:8545');

    const response = await submitPayment(app, session, q, signature);
    expect(response.statusCode).toBe(503);
    expect(response.json().error).toBe('chain_unavailable');
    const [stored] = repos.state.payments.values();
    expect(status(stored!.id)).toBe('FAILED');

    // Not stuck: the same quote now answers with the FAILED payment, and nothing is relayed twice.
    const retry = await submitPayment(app, session, q, signature);
    expect(retry.statusCode).toBe(202);
    expect(retry.json()).toMatchObject({ id: stored!.id, status: 'FAILED' });
    expect(chain.sent).toEqual([]);
  });

  it('keeps a maybe-sent payment SUBMITTED with its hash, then fails it once the quote expired with nothing on-chain', async () => {
    const { app, chain, container, repos, session, quote, status } = await setup();
    const q = await quote();
    const hash: Hex = `0x${'ab'.repeat(32)}`;
    chain.failNextWrite = new ChainUnavailableError('socket hang up after broadcast', hash);

    const response = await submitPayment(app, session, q, await signAuthorization(PAYER_KEY, q));
    expect(response.statusCode).toBe(202);
    expect(response.json()).toMatchObject({ status: 'SUBMITTED', transactions: { pay: { hash, url: `https://explorer.test/tx/${hash}` } } });
    const { id } = response.json<{ id: string }>();

    await container.workers.indexer.tick();
    expect(status(id)).toBe('SUBMITTED'); // the quote is still live: it may land

    repos.state.quotes.get(q.quote.quoteId)!.quote.expiresAt = new Date(Date.now() - 10 * 60_000);
    await container.workers.indexer.tick();
    expect(status(id)).toBe('FAILED');
    expect(repos.state.payments.get(id)?.failureReason).toBe('pay() was not mined before the quote expired');
  });

  it('keeps an unexpected relayer error SUBMITTED, and marks it PAID if pay() did land', async () => {
    const { app, chain, container, session, quote, status } = await setup();
    const q = await quote();
    // The relayer crashes after the transaction went out: emulate it landing anyway.
    const realSubmit = chain.submitPayment.bind(chain);
    chain.submitPayment = async (...args) => {
      await realSubmit(...args);
      throw new Error('relayer process crashed');
    };

    const response = await submitPayment(app, session, q, await signAuthorization(PAYER_KEY, q));
    expect(response.statusCode).toBe(202);
    const { id } = response.json<{ id: string }>();
    expect(status(id)).toBe('SUBMITTED');

    await container.workers.indexer.tick();
    expect(status(id)).toBe('PAID');
  });
});

describe('payments: settle or refund reverting on-chain', () => {
  async function paidAndPending(env: Record<string, string> = {}) {
    const ctx = await setup(env);
    const q = await ctx.quote();
    const { id } = (await submitPayment(ctx.app, ctx.session, q, await signAuthorization(PAYER_KEY, q))).json<{ id: string }>();
    await ctx.container.workers.indexer.tick();
    expect(ctx.status(id)).toBe('PAID');
    return { ...ctx, id, quoteId: q.quote.quoteId };
  }

  it('counts a settle that reverted as not SETTLED: the error is recorded, and it settles on the next try', async () => {
    const { chain, container, repos, id, quoteId, status } = await paidAndPending();

    await container.workers.payouts.tick(); // starts the payout
    chain.revertNextWrite = true;
    for (let i = 0; i < 5 && !chain.sent.some((s) => s.functionName === 'markSettled'); i++) await container.workers.payouts.tick();
    expect(status(id)).toBe('PAYOUT_PENDING');
    expect(repos.state.payouts.get(id)).toMatchObject({ status: 'SUCCEEDED', lastError: 'markSettled transaction reverted' });
    expect(await chain.getPaymentStatus(quoteId)).toBe('Paid');

    await container.workers.payouts.tick();
    expect(status(id)).toBe('SETTLED');
    expect(chain.sent.map((s) => s.functionName)).toEqual(['pay', 'markSettled', 'markSettled']);
  });

  it('counts a refund that reverted as not REFUNDED until a refund lands', async () => {
    const { chain, container, repos, id, status } = await paidAndPending({ PAYOUT_FAILURE_RATE: '1' });

    await container.workers.payouts.tick(); // starts the payout, which fails
    chain.revertNextWrite = true;
    for (let i = 0; i < 5 && !chain.sent.some((s) => s.functionName === 'refund'); i++) await container.workers.payouts.tick();
    expect(status(id)).toBe('PAYOUT_PENDING');
    expect(repos.state.payouts.get(id)).toMatchObject({ status: 'FAILED', lastError: 'refund transaction reverted' });

    await container.workers.payouts.tick();
    expect(status(id)).toBe('REFUNDED');
    expect(chain.sent.map((s) => s.functionName)).toEqual(['pay', 'refund', 'refund']);
  });
});
