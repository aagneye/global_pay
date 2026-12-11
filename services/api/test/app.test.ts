import type { FastifyInstance } from 'fastify';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { ANVIL } from './support/anvil.js';
import { buildTestApp, signIn } from './support/app.js';

describe('http app', () => {
  let app: FastifyInstance;

  beforeAll(async () => {
    ({ app } = await buildTestApp());
  });

  afterAll(async () => {
    await app.close();
  });

  it('reports health', async () => {
    const response = await app.inject({ method: 'GET', url: '/health' });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ status: 'ok' });
  });

  it('validates request bodies before calling services', async () => {
    const response = await app.inject({ method: 'POST', url: '/auth/nonce', payload: { address: 42 } });
    expect(response.statusCode).toBe(400);
    expect(response.json()).toMatchObject({ error: 'invalid_request', issues: [{ path: '/address' }] });
  });

  it('refuses a wallet that is not a 0x address', async () => {
    const response = await app.inject({ method: 'POST', url: '/auth/nonce', payload: { address: 'not-an-address' } });
    expect(response.statusCode).toBe(400);
    expect(response.json()).toMatchObject({ error: 'invalid_request', issues: [{ path: '/address' }] });
  });

  it('serves the account routes to a signed-in user', async () => {
    const { auth } = await signIn(app, ANVIL.accounts.payer.privateKey);
    const balance = await app.inject({ method: 'GET', url: '/me/balance', headers: auth });
    expect(balance.json()).toEqual({ token: ANVIL.usdc, units: '0', decimals: 6 });
    const history = await app.inject({ method: 'GET', url: '/me/payments', headers: auth });
    expect(history.json()).toEqual({ payments: [] });
  });

  it('returns 404 for unknown routes', async () => {
    expect((await app.inject({ method: 'GET', url: '/nope' })).statusCode).toBe(404);
  });
});

describe('OpenAPI', () => {
  let app: FastifyInstance;

  beforeAll(async () => {
    ({ app } = await buildTestApp());
  });

  afterAll(async () => {
    await app.close();
  });

  it('serves the spec with every route, schemas and bearer auth', async () => {
    const response = await app.inject({ method: 'GET', url: '/docs/json' });
    expect(response.statusCode).toBe(200);
    const spec = response.json();

    expect(spec.openapi).toBe('3.0.3');
    const resolve = (schema: { $ref?: string }) =>
      schema.$ref ? spec.components.schemas[schema.$ref.replace('#/components/schemas/', '')] : schema;
    expect(spec.components.securitySchemes.bearerAuth).toMatchObject({ type: 'http', scheme: 'bearer' });
    expect(Object.keys(spec.paths).sort()).toEqual([
      '/auth/nonce',
      '/auth/verify',
      '/devices',
      '/devices/{id}',
      '/health',
      '/kyc/start',
      '/kyc/status',
      '/me/balance',
      '/me/deposits',
      '/me/payments',
      '/me/profile',
      '/onramp/orders',
      '/onramp/orders/{id}',
      '/p2p/incoming',
      '/p2p/requests',
      '/p2p/requests/{id}',
      '/p2p/requests/{id}/approve',
      '/p2p/requests/{id}/authorization',
      '/p2p/requests/{id}/cancel',
      '/p2p/requests/{id}/claim',
      '/p2p/requests/{id}/decline',
      '/p2p/requests/{id}/tap',
      '/payments',
      '/payments/{id}',
      '/quotes',
    ]);

    expect(spec.paths['/kyc/status'].get.security).toEqual([{ bearerAuth: [] }]);
    const nonce = spec.paths['/auth/nonce'].post;
    expect(nonce.security).toBeUndefined();
    expect(resolve(nonce.requestBody.content['application/json'].schema).required).toEqual(['address']);

    const quotes = spec.paths['/quotes'].post;
    expect(quotes.security).toEqual([{ bearerAuth: [] }]);
    const body = resolve(quotes.requestBody.content['application/json'].schema);
    expect(body.required).toEqual(['payer', 'qrPayload']);
    expect(body.properties.fiatAmountMinor).toMatchObject({ type: 'string', pattern: '^\\d+$' });
    const created = resolve(quotes.responses['201'].content['application/json'].schema);
    expect(Object.keys(created.properties)).toEqual(
      expect.arrayContaining(['quote', 'signature', 'pricing', 'authorizationToSign']),
    );
  });

  it('serves the docs UI', async () => {
    const response = await app.inject({ method: 'GET', url: '/docs/' });
    expect(response.statusCode).toBe(200);
    expect(response.headers['content-type']).toContain('text/html');
  });
});
