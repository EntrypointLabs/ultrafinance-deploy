#!/usr/bin/env bash
# Creates the locked (no-rule) Privy policies the mainnet wallet needs to start, and writes their ids into the root .env.
# Customer wallets get one Ethereum policy; deposit addresses get one per chain. Opening them comes later, once tills and reserves exist.
set -euo pipefail
cd "$(dirname "$0")/.."

# setting reads one value from the root .env, unquoted, without printing it.
setting() { grep -E "^$1=" .env | head -1 | cut -d= -f2- | sed -E "s/^'(.*)'$/\1/"; }

app_id=$(setting WALLET_PRIVY_APP_ID)
app_secret=$(setting WALLET_PRIVY_APP_SECRET)
[[ -n $app_id && -n $app_secret ]] || { echo "WALLET_PRIVY_APP_ID and WALLET_PRIVY_APP_SECRET must be set" >&2; exit 1; }

# create posts one locked policy, reusing the idempotency key so a rerun returns the same policy, and prints its id.
create() {
  local key=$1 name=$2 chain=$3
  curl -sS --fail-with-body -m 30 https://api.privy.io/v1/policies \
    -u "$app_id:$app_secret" -H "privy-app-id: $app_id" -H "privy-idempotency-key: $key" \
    -H 'content-type: application/json' \
    -d "{\"version\":\"1.0\",\"name\":\"$name\",\"chain_type\":\"$chain\",\"rules\":[]}" |
    python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])'
}

customer=$(create ultrafinance-customer-locked-v1 "Customer wallets (locked)" ethereum)
base=$(create ultrafinance-deposit-base-locked-v1 "Deposit addresses base (locked)" ethereum)
solana=$(create ultrafinance-deposit-solana-locked-v1 "Deposit addresses solana (locked)" solana)

printf '%s\n' "$customer" | ./scripts/set-secret.sh WALLET_PRIVY_CUSTOMER_WALLET_POLICY_ID
printf '%s\n' "base=$base,solana=$solana" | ./scripts/set-secret.sh WALLET_PRIVY_DEPOSIT_POLICY_IDS
echo "customer policy $customer; deposit policies base=$base solana=$solana"
