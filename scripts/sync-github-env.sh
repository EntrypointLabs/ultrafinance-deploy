#!/usr/bin/env bash
# Pushes the VPS settings to the deploy repo on GitHub: .env.example, then .env, then deploy/vps.env, later files winning.
# Secrets become Actions secrets and the rest Actions variables; the dev issuer JWKS and MinIO TLS files go as DEPLOY_*.
# Usage: ./scripts/sync-github-env.sh [--dry-run] [owner/repo [NAME...]]; NAMEs push only those. Never prints values.
set -euo pipefail
cd "$(dirname "$0")/.."

dry=false
if [[ ${1:-} == --dry-run ]]; then dry=true; shift; fi
repo=${1:-EntrypointLabs/ultrafinance-deploy}
shift || true
only=" $* "
secret_name='(PASSWORD|SECRET|TOKEN|PRIVATE|HMAC|SEAL|DSN|CREDENTIAL|_KEY$|_KEY_|_KEYS$)'
secret_value='(api[-_]?key=|apikey=|token=|://[^/@]+:[^/@]+@)'

# Prints every KEY=value of the given env files, later files winning, with surrounding quotes removed.
merged() {
  awk '/^[A-Z][A-Z0-9_]*=/ {
    i = index($0, "="); k = substr($0, 1, i - 1); v = substr($0, i + 1)
    if (v ~ /^'\''.*'\''$/ || v ~ /^".*"$/) v = substr(v, 2, length(v) - 2)
    if (!(k in seen)) order[++n] = k
    seen[k] = 1; val[k] = v
  } END { for (j = 1; j <= n; j++) print order[j] "=" val[order[j]] }' "$@"
}

# Stores one value on GitHub as a secret or a variable, or only reports it on a dry run.
put() {
  local kind=$1 name=$2 value=$3
  echo "$kind $name"
  if [[ $kind == secret && $name != DEPLOY_* ]] && ! grep -q "STACK_SECRET_$name:" .github/workflows/deploy.yml; then
    echo "warning: the deploy workflow does not pass $name; add STACK_SECRET_$name to its Write .env step" >&2
  fi
  if $dry; then return; fi
  if [[ $kind == secret ]]; then
    gh secret set "$name" -R "$repo" --body "$value" >/dev/null
  else
    gh variable set "$name" -R "$repo" --body "$value" >/dev/null
  fi
}

skipped=()
while IFS= read -r line; do
  name=${line%%=*}
  value=${line#*=}
  if [[ $only != "  " && $only != *" $name "* ]]; then continue; fi
  if [[ -z $value ]]; then skipped+=("$name"); continue; fi
  if [[ $value == *"'"* ]]; then echo "refusing $name: value contains a single quote" >&2; exit 1; fi
  lower=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')
  if [[ $name =~ $secret_name || $lower =~ $secret_value ]]; then
    put secret "$name" "$value"
  else
    put variable "$name" "$value"
  fi
done < <(merged .env.example .env deploy/vps.env)

if [[ $only != "  " ]]; then exit 0; fi
put variable DEPLOY_DEV_ISSUER_JWKS "$(cat .dev/issuer/jwks.json)"
put variable DEPLOY_MINIO_TLS_CERT "$(cat .dev/minio/certs/public.crt)"
put variable DEPLOY_MINIO_CA_CERT "$(cat .dev/minio/ca/ca.crt)"
put secret DEPLOY_MINIO_TLS_KEY "$(cat .dev/minio/certs/private.key)"

echo "empty, not stored (${#skipped[@]}): ${skipped[*]:-}"
