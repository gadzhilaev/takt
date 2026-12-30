#!/usr/bin/env bash
# Restore a Takt backup into throwaway containers without network. Production is only read.
# Usage: takt-restore-check.sh [backup-dir]   (default /root/takt-backups/latest)
# For a cloud copy: rclone copy yandex-crypt:takt/<name> /tmp/x && takt-restore-check.sh /tmp/x
set -euo pipefail
SRC="$(readlink -f "${1:-/root/takt-backups/latest}")"
C="takt-restore-check-$$"
cleanup() { docker rm -f -v "$C" >/dev/null 2>&1 || true; }
trap cleanup EXIT

(cd "$SRC" && sha256sum -c SHA256SUMS)
[ -f "$SRC/MANIFEST.txt" ] && grep -E '^(name|git_branch|git_commit|active_slot|alembic)=' "$SRC/MANIFEST.txt"

docker run -d --name "$C" --network none --tmpfs /var/lib/postgresql/data \
  -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=check postgres:16-alpine >/dev/null
ready=0
for _ in $(seq 60); do
  # TCP answers only after the image's init-phase server has finished.
  if docker exec "$C" pg_isready -q -h 127.0.0.1 -U postgres -d check; then ready=1; break; fi
  sleep 1
done
[ "$ready" = 1 ] || { echo "ERROR: temporary postgres not ready" >&2; exit 1; }
docker exec -i "$C" pg_restore -U postgres -d check --no-owner --no-acl --exit-on-error < "$SRC/db.dump"

Q="select table_name, (xpath('/row/c/text()', query_to_xml(format('select count(*) c from %I.%I', table_schema, table_name), false, true, '')))[1]::text from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1"
RESTORED="$(docker exec "$C" psql -U postgres -d check -Atc "$Q")"
LIVE="$(docker exec -e Q="$Q" takt-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "$Q"')"
echo "tables: restored=$(wc -l <<<"$RESTORED") live=$(wc -l <<<"$LIVE")"
echo "row count differences (writes after the backup are expected):"
diff <(echo "$RESTORED") <(echo "$LIVE") || true

docker run --rm -i --network none --tmpfs /restore alpine:3.20 \
  sh -ec 'tar -C /restore -xzf -; echo "uploads restored: $(find /restore -type f | wc -l) files"' < "$SRC/uploads.tgz"
docker run --rm --network none -v takt_uploads:/data:ro alpine:3.20 \
  sh -c 'echo "uploads live: $(find /data -type f | wc -l) files"'

# Configuration: unpack into tmpfs and check presence only. Contents are never printed.
if [ -f "$SRC/config.tgz" ]; then
  docker run --rm -i --network none --tmpfs /restore alpine:3.20 sh -ec '
    tar -C /restore -xzf -
    for f in opt/takt/.env etc/takt/nginx/active-slot; do
      [ -s "/restore/$f" ] && echo "config ok: $f" || { echo "ERROR: config missing $f"; exit 1; }
    done
    n=$(find /restore/opt/takt/secrets -type f -size +0 | wc -l)
    [ "$n" -gt 0 ] || { echo "ERROR: no secrets"; exit 1; }
    echo "config ok: opt/takt/secrets ($n files)"
    echo "config ok: env keys $(grep -cE "^[A-Z_][A-Z0-9_]*=" /restore/opt/takt/.env)"
  ' < "$SRC/config.tgz"
else
  echo "WARN: no config.tgz in this backup (made before 2026-12-30)"
fi
if [ -f "$SRC/manual-backups.tar" ]; then
  echo "manual backups: $(tar -tf "$SRC/manual-backups.tar" | grep -vc '/$') files"
fi
echo "RESTORE_OK $(basename "$SRC")"
