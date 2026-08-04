#!/usr/bin/env bash
# Pulls latest main in every sibling repo and rebuilds the full stack.
# Used by hotelmind-infra's own GitHub Actions workflow (infra/nginx/compose
# changes); per-service repos (backend/ml/data) instead rebuild only their
# own service(s) directly in their own workflow for a faster, narrower deploy.
set -euo pipefail

ROOT=/opt/hotelmind

for repo in hotelmind-backend hotelmind-data hotelmind-ml hotelmind-infra; do
  echo "Updating $repo..."
  git -C "$ROOT/$repo" fetch origin main
  git -C "$ROOT/$repo" reset --hard origin/main
done

cd "$ROOT/hotelmind-infra"
docker compose build
docker compose up -d

sleep 10
curl -sf http://127.0.0.1:8000/health || {
  echo "Backend health check failed after full-stack deploy" >&2
  exit 1
}

echo "Deploy complete."
