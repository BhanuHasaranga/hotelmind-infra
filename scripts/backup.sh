#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$SCRIPT_DIR/../docker-compose.yml"
ENV_FILE="$SCRIPT_DIR/../.env"
BACKUP_DIR=/opt/hotelmind/backups
DATE=$(date +%F_%H%M%S)

# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a

mkdir -p "$BACKUP_DIR"

docker compose -f "$COMPOSE_FILE" exec -T postgres \
  pg_dump -U "${POSTGRES_USER}" "${POSTGRES_DB}" \
  | gzip > "$BACKUP_DIR/hotelmind_db_${DATE}.sql.gz"

find "$BACKUP_DIR" -name 'hotelmind_db_*.sql.gz' -mtime +7 -delete

echo "Backup written to $BACKUP_DIR/hotelmind_db_${DATE}.sql.gz"
