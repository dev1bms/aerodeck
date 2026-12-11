#!/usr/bin/env bash
# Builds the website and ships it to the server's ~/apps/aerodeck/ (Docker Compose + nginx, 127.0.0.1 only).
# Usage: AERODECK_DEPLOY_HOST=<ssh-host> website/deploy/deploy.sh [--public]
#   --public   build without noindex (only after the maintainer approves the public launch;
#              headers.conf must then drop its X-Robots-Tag line too)
# The host is never written in the repository: pass an SSH alias or address in the environment.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
host="${AERODECK_DEPLOY_HOST:?set AERODECK_DEPLOY_HOST to the server (SSH alias or user@host)}"
remote="apps/aerodeck"

python3 "$repo/website/build.py" "$@"
rev="$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo unversioned)"
if [ -n "$(git -C "$repo" status --porcelain -- website 2>/dev/null)" ]; then rev="$rev-dirty"; fi
printf '%s %s\n' "$rev" "$(date -u +%Y-%m-%dT%H:%MZ)" > "$repo/website/dist/REVISION"

ssh "$host" "mkdir -p $remote/site $remote/site.prev && rsync -a --delete $remote/site/ $remote/site.prev/"
rsync -a --delete "$repo/website/dist/" "$host:$remote/site/"
# --inplace keeps each file's inode: the container bind-mounts single files and would keep reading a replaced one.
rsync -a --inplace "$here/compose.yml" "$here/nginx.conf" "$here/headers.conf" "$host:$remote/"
ssh "$host" "cd $remote && docker compose up -d --remove-orphans >/dev/null 2>&1 && sleep 2 && docker compose exec -T web nginx -t -q && docker compose exec -T web nginx -s reload 2>/dev/null && curl -fsS http://127.0.0.1:\${AERODECK_PORT:-8650}/healthz && cat site/REVISION"
echo "deployed $rev; roll back with: ssh \$AERODECK_DEPLOY_HOST 'rsync -a --delete $remote/site.prev/ $remote/site/'"
