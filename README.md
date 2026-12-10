# ultrafinance-deploy

Runs the whole UltraFinance stack, locally with Docker Compose and in production on the VPS.

## About the Project

One `docker compose` project runs every service with its databases: routing, vendoring, wallet, the console and the landing page. The same files, with an overlay, run the production stack on the VPS behind `api.ultrafinance.xyz` and `mcp.ultrafinance.xyz`.

Built with Docker Compose, Postgres 18, Redis, Caddy and GitHub Actions.

## Features

- **One command up.** `make up` builds every image, runs the migrations in order and starts everything.
- **Local secrets filled in.** `make env` generates every local-only secret with openssl.
- **Separate databases.** Routing has its own Postgres; vendoring and wallet share the business one; data and business Redis are split.
- **Dev token issuer.** A local ES256 issuer stands in for Stytch, so staff and user tokens work offline.
- **Automatic deploys.** A green `main` build in any Go repo rebuilds the images and redeploys the VPS.

## Getting Started

### Prerequisites

- Docker with Compose v2
- `make` and `openssl`
- The service repos checked out beside this one: `ultrafinance-kit`, `ultrafinance-routing-service`, `ultrafinance-vendoring-service`, `ultrafinance-wallet-service` and `ultrafinance-frontend`
- Provider accounts for the features you need (see Provider Secrets below)

### Installation

```sh
make env          # copies .env.example to .env and fills every local-only secret with openssl
# edit .env: set the provider secrets you need (see below)
make up           # writes the dev token issuer key, builds every image, migrates, starts everything
make ps           # what is running
make logs s=wallet
make down         # stops; add volumes with `docker compose down -v` to wipe the databases
```

Other targets: `make migrate` runs only the migrations (vendoring, then wallet, then routing), `make build` builds the images, `make config` validates the compose file.

#### Provider Secrets

`make env` leaves every external secret empty. Set the ones you need in `.env`:

| Variable | Needed for |
| --- | --- |
| `WALLET_PRIVY_APP_ID`, `WALLET_PRIVY_APP_SECRET` | the wallet service; it does not start without them and keeps restarting until they are set |
| `WALLET_PRIVY_AUTHORIZATION_PRIVATE_KEY`, `WALLET_PRIVY_AUTHORIZATION_KEY_ID`, the `WALLET_PRIVY_*_POLICY_ID` and condition set ids | signing and policies (optional on testnet) |
| `VENDORING_STYTCH_*` | email-code, Google and SSO sign-in (all five or none; passkeys work without) |
| `RESEND_API_KEY` | email |
| `ROUTING_JUPITER_API_KEY`, `ROUTING_JUPITER_FEE_OWNER` | Jupiter (optional locally; the fee owner is required only with `GIN_MODE=release`) |
| `ROUTING_WORLD_API_KEY` | World markets and orders (World answers 401 without it) |
| `PHOENIX_ONBOARDER` | Phoenix registration |

Chains default to testnet: `WALLET_CHAIN_NETWORK=testnet` with Base Sepolia, Solana devnet and Hyperliquid testnet RPCs, and routing on the Hyperliquid testnet. Jupiter, Phoenix and World exist only on Solana mainnet, so routing reads mainnet for them.

#### How `.env` Maps to the Services

Unprefixed names are shared. `ROUTING_<NAME>`, `VENDORING_<NAME>` and `WALLET_<NAME>` reach that service as `<NAME>`. The compose file sets the container wiring itself: database hosts, `HTTP_ADDR`, Redis addresses, `ROUTING_AUDIENCE` and `WALLET_AUDIENCE`.

All services run with `GIN_MODE=debug` locally. Release mode would also need a real `ROUTING_JUPITER_FEE_OWNER`. Its other demands, `ROUTING_IDEMPOTENCY_HASH_KEY` and `VENDORING_ROUTING_URL`, are already set.

## Usage

### Ports

| Host port | Service |
| --- | --- |
| 3000 | console (`apps/platform`) |
| 3001 | landing page (`apps/web`) |
| 8080 | routing |
| 8081 | vendoring (console API; `VITE_API_URL`) |
| 8082 | wallet |
| 127.0.0.1:8090 | dev token issuer JWKS |
| 127.0.0.1:5433 | Postgres, routing |
| 127.0.0.1:5434 | Postgres, business |
| 127.0.0.1:6380 | Redis, data |
| 127.0.0.1:6381 | Redis, business |

If 8080, 8081 or 3000 is taken on your machine, set another host port in `.env` (for example `PORT_ROUTING=8180`, `PORT_VENDORING=8181`, `PORT_PLATFORM=3100`) and run `make up` again; when you move vendoring or the console, also change `VITE_API_URL`, `UF_APP_URL`, `VENDORING_CORS_ALLOWED_ORIGINS`, `VENDORING_WEBAUTHN_ORIGINS` and `VENDORING_CONSOLE_INVITE_URL` to the new ports. Every other port has its own `PORT_*` variable too.

### Databases

| Store | Used by | Holds |
| --- | --- | --- |
| `postgres-routing` (Postgres 18) | routing | routing's idempotency keys and rate-limit fallback counters |
| `postgres-business` (Postgres 18) | vendoring and wallet | organizations, apps, customers, wallets, the ledger |
| `redis-data` | routing | market data reads, caches and websockets |
| `redis-business` | routing, vendoring and wallet | idempotency, locks, rate limits and lockouts |

The business database's logins are created on the first start of an empty volume by `docker/postgres-business/initdb/10-roles.sh`:

| Login | Role |
| --- | --- |
| `uf_admin` | superuser; the wallet's migrator |
| `uf_vendoring` | owns vendoring's tables; runs vendoring's migrations and server |
| `uf_wallet` | the wallet server, a member of `uf_app` |
| `uf_wallet_platform` | a member of `uf_platform` |
| `uf_wallet_reconciler` | a member of `uf_reconciler` |

Migrations run as one-shot containers in release order: vendoring, wallet, then routing.

### Service-to-service Auth

Each service accepts JWKS and service URLs only over https, or over http on localhost. So routing, vendoring and wallet share the `gateway` container's network and call each other on `localhost:8080/8081/8082`.

Each service downloads the keys it trusts when it starts:

- vendoring needs the dev issuer;
- routing needs vendoring's keys and the dev issuer;
- wallet needs routing's keys and the dev issuer.

The images are distroless and have no healthcheck command, so compose cannot wait for a service to be ready. A service that starts before the one whose keys it needs exits, and its restart policy retries it until it starts.

- Routing signs its calls to the wallet with `ROUTING_AUTH_SIGNING_KEY`. Its tokens carry `wallet:read`, `hyperliquid:sign` and `solana:sign`, and the wallet accepts them through `WALLET_AUTH_SERVICE_ISSUERS`.
- Vendoring's market sync signs its calls to routing with `VENDORING_AUTH_SIGNING_KEY`. Routing accepts them through `ROUTING_AUTH_SERVICE_ISSUERS`.
- Staff and user tokens come from a local dev issuer. `make dev-issuer` writes an ES256 key pair to `.dev/issuer/`, and the gateway serves the public half at `http://localhost:8090/.well-known/jwks.json`. Sign a token with `.dev/issuer/private.pem`, using these values:
  - `kid`: `uf-dev-issuer`;
  - `iss`: `ultrafinance-dev-staff` (`AUTH_STAFF_ISSUER`) for staff tokens, or `ultrafinance-dev-users` for routing's user tokens;
  - `aud`: the target service's `*_AUTH_AUDIENCE`;
  - `sub`: a `platform_user.subject` for staff tokens, which for the bootstrap admin and rows added without a `subject` is the row id.

  The dev issuer signs ES256, which `AUTH_STAFF_ALGORITHMS` / `ROUTING_AUTH_USER_ALGORITHMS` (default `EdDSA,ES256`) accept. In production staff and user tokens are session JWTs from a separate Stytch B2B project used only for staff, signed RS256: set the issuer to `stytch.com/<project id>`, the JWKS URL to `https://api.stytch.com/v1/b2b/sessions/jwks/<project id>`, the `*_AUDIENCE` to the project id and the `*_ALGORITHMS` to `RS256`. RS256 is then accepted from that issuer only. The steps are in `ultrafinance-wallet-service/PRODUCTION.md` section 14.

`.env` and `.dev/` are git-ignored and excluded from every Docker build context.

### VPS Deploy

`.github/workflows/deploy.yml` builds routing, vendoring and wallet from the main branches into GHCR and runs the stack on the VPS with `deploy/compose.vps.yml`. It runs on a push to main here, on each Go repo's green main build (a `deploy` dispatch), or by hand.

- **Resources:** the overlay caps every container so the whole stack uses at most 3 CPUs and about 5 GiB, half the VPS. It publishes no host ports.
- **Traffic:** the VPS's shared edge Caddy (`/opt/membrs/caddy`) serves `deploy/ultrafinance.caddy`. `api.ultrafinance.xyz` splits `/v1` between routing, wallet and vendoring, and `mcp.ultrafinance.xyz/mcp` reaches vendoring's MCP. `/internal/*` is never public.
- **Settings:** `./scripts/sync-github-env.sh` lays `deploy/vps.env` over `.env` and stores the result on the deploy repo, secrets as Actions secrets and the rest as variables. Empty values are skipped. Add `--dry-run` to list names only. The workflow turns them back into the VPS's `.env`.
- **Setup by hand:** `KIT_TOKEN`, `DEPLOY_SSH_KEY`, `DEPLOY_HOST` and `DEPLOY_KNOWN_HOSTS` on the deploy repo, and `DEPLOY_DISPATCH_TOKEN` on each Go repo.

## Contributing

This is a private EntrypointLabs repository and does not take outside contributions.

Team members push to `main`. Run `make config` to validate the compose file first. A push to `main` redeploys the VPS.

## License

Proprietary. Copyright (c) 2026 EntrypointLabs. All rights reserved.

UltraFinance is a commercial product. You may not copy, modify, distribute or reuse this code, in whole or in part, without written permission from EntrypointLabs. See [LICENSE](LICENSE) for the full terms.
