#!/usr/bin/env bash
# Asks for each named setting with hidden input and writes it into the root .env, never printing the value.
# Usage: ./scripts/set-secret.sh NAME [NAME...]. Values are single-quoted so docker compose takes them literally.
set -euo pipefail
cd "$(dirname "$0")/.."
file=.env
for name in "$@"; do
  if [[ ! $name =~ ^[A-Z][A-Z0-9_]*$ ]]; then echo "not a setting name: $name" >&2; exit 1; fi
  read -rsp "$name (input hidden, Enter to skip): " value; echo
  if [[ -z $value ]]; then echo "$name skipped"; continue; fi
  if [[ $value == *"'"* ]]; then echo "$name not set: value contains a single quote" >&2; continue; fi
  tmp=$(mktemp)
  NAME=$name VALUE=$value awk 'BEGIN { n = ENVIRON["NAME"]; line = n "='\''" ENVIRON["VALUE"] "'\''" }
    index($0, n "=") == 1 { if (!done) print line; done = 1; next } { print }
    END { if (!done) print line }' "$file" > "$tmp"
  cat "$tmp" > "$file"; rm -f "$tmp"
  echo "$name set"
done
