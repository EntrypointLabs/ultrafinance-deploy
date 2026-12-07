# Runs the whole local stack with docker compose: `make env` once, fill in provider secrets, then `make up`.
# env copies .env.example to .env and fills every local-only secret with openssl; dev-issuer writes the local token
# issuer's key pair to .dev/issuer/ (public JWKS served by the gateway). Both refuse to overwrite existing files.
# Pass s=<service> to logs to follow one service, for example `make logs s=wallet`.

.PHONY: env dev-issuer up down logs migrate build ps config

COMPOSE := docker compose
DEV_ISSUER := .dev/issuer
HEX_SECRETS := BUSINESS_POSTGRES_SUPERUSER_PASSWORD VENDORING_POSTGRES_PASSWORD WALLET_POSTGRES_PASSWORD \
	WALLET_POSTGRES_PLATFORM_PASSWORD WALLET_POSTGRES_RECONCILER_PASSWORD ROUTING_POSTGRES_PASSWORD \
	REDIS_BUSINESS_PASSWORD ROUTING_REDIS_DATA_PASSWORD ROUTING_IDEMPOTENCY_HASH_KEY
KEY_SECRETS := ROUTING_AUTH_SIGNING_KEY VENDORING_AUTH_SIGNING_KEY VENDORING_SECRET_SEAL_KEY \
	WALLET_IDEMPOTENCY_HMAC_KEY WALLET_SQUADS_CREATE_KEY_SECRET

env:
	@if [ -f .env ]; then echo ".env already exists; delete it first to generate a new one"; exit 1; fi
	@cp .env.example .env.tmp
	@for v in $(HEX_SECRETS); do sed -i.bak "s|^$$v=$$|$$v=$$(openssl rand -hex 24)|" .env.tmp; done
	@for v in $(KEY_SECRETS); do sed -i.bak "s|^$$v=$$|$$v=$$(openssl rand -base64 32)|" .env.tmp; done
	@sed -i.bak "s|^VENDORING_CUSTOMER_REF_HMAC_KEYS=$$|VENDORING_CUSTOMER_REF_HMAC_KEYS=1=$$(openssl rand -base64 32)|" .env.tmp
	@rm -f .env.tmp.bak
	@chmod 600 .env.tmp
	@mv .env.tmp .env
	@echo "wrote .env; set the provider secrets (WALLET_PRIVY_*, VENDORING_STYTCH_*, RESEND_API_KEY) you need"

dev-issuer: $(DEV_ISSUER)/jwks.json

$(DEV_ISSUER)/jwks.json:
	@mkdir -p $(DEV_ISSUER)
	@openssl ecparam -name prime256v1 -genkey -noout -out $(DEV_ISSUER)/private.pem
	@chmod 600 $(DEV_ISSUER)/private.pem
	@openssl ec -in $(DEV_ISSUER)/private.pem -pubout -outform DER 2>/dev/null | tail -c 64 > $(DEV_ISSUER)/xy.bin
	@x=$$(head -c 32 $(DEV_ISSUER)/xy.bin | openssl base64 -A | tr '+/' '-_' | tr -d '='); \
	y=$$(tail -c 32 $(DEV_ISSUER)/xy.bin | openssl base64 -A | tr '+/' '-_' | tr -d '='); \
	printf '{"keys":[{"kty":"EC","crv":"P-256","alg":"ES256","use":"sig","kid":"uf-dev-issuer","x":"%s","y":"%s"}]}\n' "$$x" "$$y" > $@
	@rm -f $(DEV_ISSUER)/xy.bin
	@echo "wrote $(DEV_ISSUER)/jwks.json; sign dev tokens with $(DEV_ISSUER)/private.pem"

up: dev-issuer
	@if [ ! -f .env ]; then echo "no .env: run make env first"; exit 1; fi
	$(COMPOSE) up -d --build

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=200 $(s)

migrate: dev-issuer
	$(COMPOSE) run --rm --build migrate-routing

build:
	$(COMPOSE) build

ps:
	$(COMPOSE) ps -a

config:
	$(COMPOSE) config -q
