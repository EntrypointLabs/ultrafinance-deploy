#!/bin/sh
# Creates the business database's roles on the first start of an empty volume (Postgres runs initdb scripts once).
# The uf_* group roles are the ones the wallet migrations grant to; its migrate creates them only when missing.
# Logins: vendoring owns its tables, and each wallet pool is a plain member of one group, as the wallet requires.
# Names and passwords come from the container environment, which compose fills from the root .env.
set -eu

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v vendoring_user="$VENDORING_POSTGRES_USER" -v vendoring_password="$VENDORING_POSTGRES_PASSWORD" \
  -v wallet_user="$WALLET_POSTGRES_USER" -v wallet_password="$WALLET_POSTGRES_PASSWORD" \
  -v platform_user="$WALLET_POSTGRES_PLATFORM_USER" -v platform_password="$WALLET_POSTGRES_PLATFORM_PASSWORD" \
  -v reconciler_user="$WALLET_POSTGRES_RECONCILER_USER" -v reconciler_password="$WALLET_POSTGRES_RECONCILER_PASSWORD" \
  <<'SQL'
create role ledger_owner nologin;
create role uf_app nologin;
create role uf_platform nologin;
create role uf_reconciler nologin;

create role :"vendoring_user" login password :'vendoring_password';
grant usage, create on schema public to :"vendoring_user";

create role :"wallet_user" login password :'wallet_password' in role uf_app;
create role :"platform_user" login password :'platform_password' in role uf_platform;
create role :"reconciler_user" login password :'reconciler_password' in role uf_reconciler;
SQL
