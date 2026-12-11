# Demo site

Live at <https://globalpay-aevum.vercel.app> (a Vercel project named `globalpay-aevum`).

A static one-page site for the Aevum Builder Challenge entry: what GlobalPay does, how a payment works, the Aevum facts, the safety controls, what is real and what is simulated, and the on-chain proof. No build step and no dependencies: plain HTML, CSS and one small script.

- `proof.json` holds the deployed contract address, the payment transactions and the demo video path. While `settlement` is `null` the page says the contract is not deployed yet; it never shows placeholder links. Fill it in after a deployment (see [docs/aevum.md](../../docs/aevum.md)).
- `vercel.json` sets security headers and clean URLs.

Preview locally with any static server, for example `npx serve apps/web`.
