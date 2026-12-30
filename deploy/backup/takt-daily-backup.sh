#!/usr/bin/env bash
# Daily Takt backup: PostgreSQL (takt-db), takt_uploads volume, configuration and secrets.
# Together with the Git repository this is enough to rebuild Takt on a clean server.
# Installed as /usr/local/sbin/takt-daily-backup.sh, run by takt-daily-backup.timer.
set -euo pipefail
umask 077

BACKUP_ROOT="/root/takt-backups"
APP_ROOT="/opt/takt"
MIN_FREE_MB=2048
KEEP_DAILY_DAYS=14
KEEP_WEEKLY_DAYS=56
KEEP_MONTHLY_DAYS=180

# Takt-specific configuration, relative to /. Shared server parts (VPN, nginx edge,
# certificates, SSH, firewall) are covered by server-config-backup, not here.
CONFIG_ITEMS=(
  opt/takt/.env
  opt/takt/secrets
  opt/takt/tmp-scripts
  etc/takt
)

mkdir -p "$BACKUP_ROOT"
exec 9>/var/lock/takt-daily-backup.lock
flock -n 9 || { echo "ERROR: backup already running" >&2; exit 75; }

FREE_MB="$(df -Pm "$BACKUP_ROOT" | awk 'NR==2 {print $4}')"
[ "$FREE_MB" -ge "$MIN_FREE_MB" ] || { echo "ERROR: free disk ${FREE_MB}MB" >&2; exit 78; }
docker volume inspect takt_uploads >/dev/null
for item in opt/takt/.env opt/takt/secrets etc/takt; do
  [ -e "/$item" ] || { echo "ERROR: /$item missing" >&2; exit 78; }
done

TS="$(date -u +%Y%m%dT%H%M%SZ)"
KIND=daily
if [ "$(date -u +%d)" = 01 ]; then KIND=monthly
elif [ "$(date -u +%u)" = 7 ]; then KIND=weekly; fi

NAME="$KIND-$TS"
TMP="$BACKUP_ROOT/.partial-$NAME"
mkdir "$TMP"
trap 'rm -rf -- "$TMP"' EXIT

docker exec takt-db sh -c \
  'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --format=custom' > "$TMP/db.dump"
test -s "$TMP/db.dump"
docker exec -i takt-db pg_restore --list < "$TMP/db.dump" > "$TMP/db.list"
test -s "$TMP/db.list"

docker run --rm --network none -v takt_uploads:/data:ro alpine:3.20 \
  tar -C /data -czf - . > "$TMP/uploads.tgz"
tar -tzf "$TMP/uploads.tgz" >/dev/null

# .env backups, Takt systemd units and these scripts are small and help on a clean server.
shopt -s nullglob
EXTRA=()
for p in /opt/takt/.env.bak* /etc/systemd/system/takt-*.service /etc/systemd/system/takt-*.timer \
  /usr/local/sbin/takt-*.sh; do EXTRA+=("${p#/}"); done
shopt -u nullglob
items=()
for item in "${CONFIG_ITEMS[@]}" "${EXTRA[@]}"; do [ -e "/$item" ] && items+=("$item"); done
tar -C / -czf "$TMP/config.tgz" "${items[@]}"
tar -tzf "$TMP/config.tgz" > "$TMP/config.list"
grep -qx 'opt/takt/.env' "$TMP/config.list"

# Manual pre-migration copies made during deployments (already compressed).
if [ -d "$APP_ROOT/backups" ]; then
  tar -C "$APP_ROOT" -cf "$TMP/manual-backups.tar" backups
  tar -tf "$TMP/manual-backups.tar" >/dev/null
fi

{
  echo "name=$NAME"
  echo "created_utc=$TS"
  echo "host=$(hostname)"
  echo "git_branch=$(git -C "$APP_ROOT" symbolic-ref --short HEAD 2>/dev/null || echo detached)"
  echo "git_commit=$(git -C "$APP_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "git_remote=$(git -C "$APP_ROOT" remote get-url origin 2>/dev/null | sed 's#//[^@]*@#//#' || echo unknown)"
  echo "active_slot=$(cat /etc/takt/nginx/active-slot 2>/dev/null || echo unknown)"
  echo "alembic=$(docker exec takt-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "select version_num from alembic_version"' 2>/dev/null | tr '\n' ' ')"
  docker ps --filter name=takt- --format 'container={{.Names}} image={{.Image}} status={{.Status}}'
} > "$TMP/MANIFEST.txt"

(cd "$TMP" && sha256sum -- * > SHA256SUMS)
mv "$TMP" "$BACKUP_ROOT/$NAME"
trap - EXIT
ln -sfn "$BACKUP_ROOT/$NAME" "$BACKUP_ROOT/latest"

# Runs only after a successful backup, so failures never thin out old copies.
prune() {
  find "$BACKUP_ROOT" -maxdepth 1 -type d -name "$1-*" -mtime +"$2" -print -exec rm -rf -- {} +
}
prune daily "$KEEP_DAILY_DAYS"
prune weekly "$KEEP_WEEKLY_DAYS"
prune monthly "$KEEP_MONTHLY_DAYS"

echo "BACKUP_OK $NAME db=$(stat -c %s "$BACKUP_ROOT/$NAME/db.dump") uploads=$(stat -c %s "$BACKUP_ROOT/$NAME/uploads.tgz") config=$(stat -c %s "$BACKUP_ROOT/$NAME/config.tgz")"
