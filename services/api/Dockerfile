# GlobalPay API as a container, for the Aevum testnet demo.
# From the repository root:  docker compose --profile demo up --build
# It reads its settings from services/api/.env.testnet (made by `npm run testnet -- init`), see the README.
FROM node:22-slim

# Prisma needs OpenSSL; ca-certificates lets the API reach the public RPC and rate feed over HTTPS.
RUN apt-get update \
  && apt-get install -y --no-install-recommends openssl ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install first, so this layer is cached until the dependencies change. `postinstall` runs `prisma generate`,
# which needs the schema and the Prisma config.
COPY package.json package-lock.json prisma.config.ts ./
COPY prisma ./prisma
RUN npm ci

COPY . .

EXPOSE 3000
# Apply the database migrations, then start the API (it also runs the indexer and payout workers).
CMD ["sh", "-c", "npx prisma migrate deploy && npm start"]
