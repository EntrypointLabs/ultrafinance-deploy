#!/usr/bin/env bash
# Run on the VPS from the stack's folder by the deploy workflow, touching only routing, vendoring, wallet and the staff
# admin, never data. Usage: bash deploy/apps.sh record | wait SECONDS | restore. record pins the images the apps run now,
# wait polls every app's /healthz on the edge network until SECONDS pass, and restore puts the recorded images back.
set -euo pipefail
cd "$(dirname "$0")/.."

apps=(routing vendoring wallet admin)
targets=(ultrafinance-gateway:8080 ultrafinance-gateway:8081 ultrafinance-gateway:8082 ultrafinance-admin:8080)
recorded=.previous-apps.yml

# Runs docker compose with the VPS overlay and any arguments given.
compose() {
  docker compose -f docker-compose.yml -f deploy/compose.vps.yml "$@"
}

# Writes a compose override that pins each running app to the image it runs now, or an empty file on a first deploy.
record() {
  local app id image
  : > "$recorded"
  for app in "${apps[@]}"; do
    id=$(compose ps -q "$app")
    if [[ -z $id ]]; then continue; fi
    image=$(docker inspect -f '{{.Config.Image}}' "$id")
    if [[ ! -s $recorded ]]; then echo "services:" > "$recorded"; fi
    printf '  %s:\n    image: %s\n' "$app" "$image" >> "$recorded"
    echo "$app runs $image"
  done
}

# Reports whether the app at the given host:port on the edge network answers its health check.
healthy() {
  docker run --rm --network "${UF_EDGE_NETWORK:-membrs-edge-production}" curlimages/curl:8.17.0 \
    -fsS -o /dev/null "http://$1/healthz" 2>/dev/null
}

# Waits until every app is healthy, failing with the apps' recent logs once the given seconds have passed.
wait_healthy() {
  local deadline=$((SECONDS + $1)) i
  for i in "${!apps[@]}"; do
    until healthy "${targets[$i]}"; do
      if ((SECONDS >= deadline)); then
        echo "${apps[$i]} never became healthy" >&2
        compose logs --tail=80 "${apps[@]}" >&2
        return 1
      fi
      sleep 5
    done
    echo "${apps[$i]} healthy"
  done
}

# Starts the recorded images again for the apps that had one, leaving the databases, Redis and MinIO alone.
restore() {
  local pinned
  mapfile -t pinned < <(grep -oE '^  [a-z]+' "$recorded" 2>/dev/null | tr -d ' ')
  if ((${#pinned[@]} == 0)); then
    echo "no earlier app images were recorded, so there is nothing to roll back to" >&2
    return 1
  fi
  compose -f "$recorded" up -d --no-deps "${pinned[@]}"
  echo "rolled back ${pinned[*]} to the recorded images"
}

case ${1:-} in
  record) record ;;
  wait) wait_healthy "${2:?seconds to wait}" ;;
  restore) restore ;;
  *) echo "usage: bash deploy/apps.sh record | wait SECONDS | restore" >&2; exit 2 ;;
esac
