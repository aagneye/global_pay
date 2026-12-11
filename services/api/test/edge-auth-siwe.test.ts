import { randomBytes } from 'node:crypto';
import { decodeJwt } from 'jose';
import { generatePrivateKey, privateKeyToAccount } from 'viem/accounts';
import { createSiweMessage } from 'viem/siwe';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { AuthService } from '../src/modules/auth/service.js';
import { AccessTokens } from '../src/modules/auth/tokens.js';
import { ANVIL } from './support/anvil.js';
import { type TestApp, buildTestApp } from './support/app.js';
import { createMemoryRepositories } from './support/memory-repositories.js';

vi.setConfig({ testTimeout: 30_000 });

const DOMAIN = 'globalpay.local';
const payer = privateKeyToAccount(ANVIL.accounts.payer.privateKey);
const stranger = privateKeyToAccount(generatePrivateKey());

let testApp: TestApp | undefined;
afterEach(async () => {
  await testApp?.app.close();
  testApp = undefined;
});

async function setup(env: Record<string, string> = {}) {
  testApp = await buildTestApp({ env });
  const { app } = testApp;
  const nonce = async (address: string = payer.address) => {
    const response = await app.inject({ method: 'POST', url: '/auth/nonce', payload: { address } });
    expect(response.statusCode).toBe(200);
    return response.json<{ nonce: string; message: string; expiresAt: string }>();
  };
  const verify = (payload: object) => app.inject({ method: 'POST', url: '/auth/verify', payload });
  /** A correctly signed sign-in for `account`. */
  const signedIn = async (account = payer) => {
    const { message, nonce: issued } = await nonce(account.address);
    return { message, nonce: issued, signature: await account.signMessage({ message }) };
  };
  return { app, nonce, verify, signedIn };
}

function expectRefused(response: { statusCode: number; json(): { error?: string } }, status: number, error: string) {
  expect(response.statusCode).toBe(status);
  expect(response.json().error).toBe(error);
}

describe('Sign-In with Ethereum edge cases: nonces', () => {
  it('refuses a nonce the server never issued, even when correctly signed', async () => {
    const { nonce, verify } = await setup();
    const { expiresAt } = await nonce();
    const forged = randomBytes(16).toString('hex');
    const message = createSiweMessage({
      address: payer.address,
      chainId: ANVIL.chainId,
      domain: DOMAIN,
      uri: `https://${DOMAIN}`,
      version: '1',
      nonce: forged,
      expirationTime: new Date(expiresAt),
    });
    expectRefused(await verify({ message, signature: await payer.signMessage({ message }) }), 401, 'invalid_nonce');
  });

  it("refuses one wallet's nonce for another wallet, and leaves it usable by its owner", async () => {
    const { nonce, verify } = await setup();
    const { message, nonce: payerNonce, expiresAt } = await nonce(payer.address);
    const hijacked = createSiweMessage({
      address: stranger.address,
      chainId: ANVIL.chainId,
      domain: DOMAIN,
      uri: `https://${DOMAIN}`,
      version: '1',
      nonce: payerNonce,
      expirationTime: new Date(expiresAt),
    });
    expectRefused(await verify({ message: hijacked, signature: await stranger.signMessage({ message: hijacked }) }), 401, 'invalid_nonce');

    const owner = await verify({ message, signature: await payer.signMessage({ message }) });
    expect(owner.statusCode).toBe(200);
  });

  it('does not burn the nonce on a bad signature', async () => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    const wrong = await stranger.signMessage({ message: signed.message });
    expectRefused(await verify({ message: signed.message, signature: wrong }), 401, 'invalid_signature');
    expect((await verify({ message: signed.message, signature: signed.signature })).statusCode).toBe(200);
  });

  it('accepts exactly one of two concurrent sign-ins with the same signed nonce', async () => {
    const { verify, signedIn } = await setup();
    const { message, signature } = await signedIn();
    const responses = await Promise.all([verify({ message, signature }), verify({ message, signature })]);
    expect(responses.map((r) => r.statusCode).sort()).toEqual([200, 401]);
    expect(responses.find((r) => r.statusCode === 401)?.json().error).toBe('invalid_nonce');
  });

  it('keeps every outstanding nonce usable until it is used or expires', async () => {
    const { verify, signedIn } = await setup();
    const first = await signedIn();
    const second = await signedIn();
    expect(second.nonce).not.toBe(first.nonce);
    expect((await verify(second)).statusCode).toBe(200);
    expect((await verify(first)).statusCode).toBe(200);
  });

  it.each([
    ['39 hex characters', () => payer.address.slice(0, -1)],
    ['41 hex characters', () => `${payer.address}a`],
    ['no 0x prefix', () => payer.address.slice(2)],
    ['a 64-character hex key', () => 'ab'.repeat(32)],
    ['a name', () => 'alice.eth'],
    ['an empty address', () => ''],
    ['an over-long address', () => 'a'.repeat(129)],
  ])('refuses a nonce for %s', async (_name, address) => {
    const { app } = await setup();
    const response = await app.inject({ method: 'POST', url: '/auth/nonce', payload: { address: address() } });
    expectRefused(response, 400, 'invalid_request');
  });

  it('accepts a lower-case or upper-case address and signs the checksummed one', async () => {
    const { nonce } = await setup();
    for (const address of [payer.address.toLowerCase(), `0x${payer.address.slice(2).toUpperCase()}`]) {
      expect((await nonce(address)).message).toContain(payer.address);
    }
  });
});

describe('Sign-In with Ethereum edge cases: signatures', () => {
  it('refuses a signature over a different message', async () => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    const other = await payer.signMessage({ message: `${signed.message}\n` });
    expectRefused(await verify({ message: signed.message, signature: other }), 401, 'invalid_signature');
    // The nonce wasn't spent.
    expect((await verify(signed)).statusCode).toBe(200);
  });

  it.each([
    ['without the 0x prefix', (s: string) => s.slice(2)],
    ['as base64', (s: string) => Buffer.from(s.slice(2), 'hex').toString('base64')],
    ['with an odd number of hex digits', (s: string) => s.slice(0, -1)],
    ['with surrounding whitespace', (s: string) => ` ${s} `],
  ])('refuses a signature encoded %s as a bad request', async (_name, encode) => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    expectRefused(await verify({ message: signed.message, signature: encode(signed.signature) }), 400, 'invalid_request');
    // The well-formed signature still works afterwards: the nonce wasn't spent.
    expect((await verify(signed)).statusCode).toBe(200);
  });

  it.each([
    ['63 bytes', (s: string) => s.slice(0, -2 * 2)],
    ['66 bytes', (s: string) => `${s}00`],
    ['all zeros', () => `0x${'00'.repeat(65)}`],
    ['one byte', () => '0x00'],
  ])('refuses a signature of %s as a bad signature', async (_name, change) => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    expectRefused(await verify({ message: signed.message, signature: change(signed.signature) }), 401, 'invalid_signature');
    expect((await verify(signed)).statusCode).toBe(200);
  });

  it('validates the signature length at the schema', async () => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    expectRefused(await verify({ ...signed, signature: '' }), 400, 'invalid_request');
    expectRefused(await verify({ ...signed, signature: `0x${'ab'.repeat(500)}ab` }), 400, 'invalid_request');
  });
});

describe('Sign-In with Ethereum edge cases: the message', () => {
  it.each([
    ['an expiry that is not a date', (m: string) => m.replace(/Expiration Time: \S+/, 'Expiration Time: never')],
    ['a past expiry', (m: string) => m.replace(/Expiration Time: \S+/, 'Expiration Time: 2020-01-01T00:00:00.000Z')],
    ['a future not-before', (m: string) => `${m}\nNot Before: 2099-01-01T00:00:00.000Z`],
  ])('refuses a re-signed message with %s', async (_name, change) => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    const changed = change(signed.message);
    expect(changed).not.toBe(signed.message);
    const response = await verify({ message: changed, signature: await payer.signMessage({ message: changed }) });
    expect(response.statusCode).toBe(401);
    expect(['invalid_siwe_message', 'invalid_nonce']).toContain(response.json().error);
    // The refusal didn't spend the nonce.
    expect((await verify(signed)).statusCode).toBe(200);
  });

  it('refuses a message over 2,000 characters at the schema', async () => {
    const { verify, signedIn } = await setup();
    const signed = await signedIn();
    expectRefused(await verify({ ...signed, message: `${signed.message}${' '.repeat(2_000)}` }), 400, 'invalid_request');
  });
});

describe('Sign-In with Ethereum edge cases: the access token', () => {
  it('names the user and wallet, and lasts JWT_TTL_SECONDS', async () => {
    const { verify, signedIn } = await setup({ JWT_TTL_SECONDS: '900' });
    const signed = await signedIn();
    const before = Date.now();
    const response = await verify(signed);
    const after = Date.now();
    expect(response.statusCode).toBe(200);
    const body = response.json<{ token: string; tokenType: string; expiresAt: string; user: { id: string; walletAddress: string } }>();
    expect(body.tokenType).toBe('Bearer');
    expect(body.user.walletAddress).toBe(payer.address.toLowerCase());
    const claims = decodeJwt(body.token);
    expect(claims).toMatchObject({ sub: body.user.id, wallet: payer.address.toLowerCase(), iss: 'globalpay-api', aud: 'globalpay-app' });
    expect(claims.exp! - claims.iat!).toBe(900);
    // Issued-at is whole seconds, so expiry is 900 s after the request, give or take that rounding.
    const expiresAt = new Date(body.expiresAt).getTime();
    expect(expiresAt).toBe(claims.exp! * 1000);
    expect(expiresAt).toBeGreaterThan(before + 899_000 - 1);
    expect(expiresAt).toBeLessThanOrEqual(after + 900_000);
  });

  it('gives two wallets two users, and one wallet the same user each time', async () => {
    const { verify, signedIn } = await setup();
    const a = (await verify(await signedIn())).json<{ user: { id: string } }>();
    const b = (await verify(await signedIn(stranger))).json<{ user: { id: string; walletAddress: string } }>();
    const again = (await verify(await signedIn())).json<{ user: { id: string } }>();
    expect(b.user.walletAddress).toBe(stranger.address.toLowerCase());
    expect(b.user.id).not.toBe(a.user.id);
    expect(again.user.id).toBe(a.user.id);
  });

  it('refuses a stale bearer token even on the sign-in routes (the app must drop it to sign in again)', async () => {
    const { app } = await setup();
    const stale = { authorization: 'Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.c2lnbmF0dXJl' };
    const response = await app.inject({ method: 'POST', url: '/auth/nonce', headers: stale, payload: { address: payer.address } });
    expectRefused(response, 401, 'invalid_token');
    const fresh = await app.inject({ method: 'POST', url: '/auth/nonce', payload: { address: payer.address } });
    expect(fresh.statusCode).toBe(200);
  });
});

describe('Sign-In with Ethereum edge cases: expiry (AuthService clock)', () => {
  function service(clock: { now: Date }) {
    const repos = createMemoryRepositories();
    return new AuthService({
      users: repos.users,
      nonces: repos.nonces,
      tokens: new AccessTokens({ secret: 'k'.repeat(32), ttlSeconds: 3600, now: () => clock.now }),
      chainId: ANVIL.chainId,
      domain: DOMAIN,
      nonceTtlSeconds: 300,
      now: () => clock.now,
    });
  }

  it('accepts a sign-in 1 ms before expiry and refuses it at the exact expiry', async () => {
    const clock = { now: new Date('2026-11-14T12:00:00.000Z') };
    const auth = service(clock);
    const first = await auth.createNonce(payer.address);
    const second = await auth.createNonce(payer.address);
    expect(first.expiresAt.toISOString()).toBe('2026-11-14T12:05:00.000Z');

    clock.now = new Date(first.expiresAt.getTime() - 1);
    const ok = await auth.verify(first.message, await payer.signMessage({ message: first.message }));
    expect(ok.user.walletAddress).toBe(payer.address.toLowerCase());

    clock.now = new Date(second.expiresAt.getTime());
    await expect(auth.verify(second.message, await payer.signMessage({ message: second.message }))).rejects.toMatchObject({
      code: 'invalid_siwe_message',
      statusCode: 401,
    });
  });

  it("doesn't extend an expired nonce when the signer rewrites the message's Expiration Time", async () => {
    const clock = { now: new Date('2026-11-14T12:00:00.000Z') };
    const auth = service(clock);
    const { message } = await auth.createNonce(payer.address);
    clock.now = new Date('2026-11-14T12:06:00.000Z');
    const extended = message.replace(/Expiration Time: \S+/, 'Expiration Time: 2026-11-14T13:00:00.000Z');
    await expect(auth.verify(extended, await payer.signMessage({ message: extended }))).rejects.toMatchObject({
      code: 'invalid_nonce',
      statusCode: 401,
    });
  });
});
