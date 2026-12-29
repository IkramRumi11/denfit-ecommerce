#!/bin/bash
set -e

# Run from the repository root after configuring .env.production.
runtime_env=${DENFIT_RUNTIME_ENV_FILE:-.env.production}
if [ ! -f "$runtime_env" ]; then
  echo "Set up .env.production from .env.production.example before deploying." >&2
  exit 1
fi
runtime_env="$(cd -- "$(dirname -- "$runtime_env")" && pwd -P)/$(basename -- "$runtime_env")"
export DENFIT_RUNTIME_ENV_FILE="$runtime_env"
compose=(docker compose --env-file "$runtime_env" -f docker-compose.yml -f docker-compose.prod.yml)

if grep -Eq 'CHANGE_ME|^[A-Za-z0-9_]+=your-|^JWT_SECRET=replace_with_' "$runtime_env"; then
  echo "Replace the placeholders in the production environment file." >&2
  exit 1
fi

echo "Validating the production Compose configuration."
"${compose[@]}" config --quiet

echo "Building and starting the production services."
"${compose[@]}" up -d --build --wait --wait-timeout 120
"${compose[@]}" ps

if ! curl --fail --silent --show-error --max-time 10 http://localhost/api/v1/health >/dev/null; then
  echo "The storefront proxy did not reach a healthy API." >&2
  "${compose[@]}" logs backend --tail=30
  exit 1
fi
echo "The storefront proxy reached the API."

"${compose[@]}" exec -T mongo mongosh --eval 'if (!db.hello().isWritablePrimary) quit(1)' --quiet
"${compose[@]}" logs --tail=10 email-worker notification-worker

echo "Verify the target TLS ingress and release checks before routing public traffic."
