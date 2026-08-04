#!/usr/bin/env bash
set -euo pipefail

FILE="${1:?Usage: restore.sh <path-to-.sql.gz>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$SCRIPT_DIR/../docker-compose.yml"
ENV_FILE="$SCRIPT_DIR/../.env"

# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a

echo "Restoring $FILE into ${POSTGRES_DB} — this will overwrite existing data."
read -rp "Type 'yes' to continue: " CONFIRM
[ "$CONFIRM" = "yes" ] || { echo "Aborted."; exit 1; }

gunzip -c "$FILE" | docker compose -f "$COMPOSE_FILE" exec -T postgres \
  psql -U "${POSTGRES_USER}" "${POSTGRES_DB}"

echo "Restore complete."
