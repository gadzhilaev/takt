#!/usr/bin/env bash
# Daily encrypted offsite copy of the latest Takt backup to Yandex Disk (rclone crypt remote).
# Installed as /usr/local/sbin/takt-yandex-backup.sh, run by takt-yandex-backup.timer.
set -euo pipefail

BACKUP_ROOT="/root/takt-backups"
REMOTE="yandex-crypt:takt"
# Remote retention by kind, newest first. Same kinds as the local daily script.
KEEP_DAILY=14
KEEP_WEEKLY=8
KEEP_MONTHLY=6
MAX_AGE_HOURS=36

exec 9>/var/lock/takt-yandex-backup.lock
flock -n 9 || { echo "ERROR: upload already running" >&2; exit 75; }

SRC="$(readlink -f "$BACKUP_ROOT/latest")"
NAME="$(basename "$SRC")"
[[ "$NAME" =~ ^(daily|weekly|monthly)-[0-9]{8}T[0-9]{6}Z$ ]] || { echo "ERROR: unexpected backup name $NAME" >&2; exit 79; }
AGE_HOURS=$(( ($(date +%s) - $(stat -c %Y "$SRC/SHA256SUMS")) / 3600 ))
[ "$AGE_HOURS" -le "$MAX_AGE_HOURS" ] || { echo "ERROR: latest backup is ${AGE_HOURS}h old" >&2; exit 79; }
(cd "$SRC" && sha256sum --quiet -c SHA256SUMS)
[ -s "$SRC/config.tgz" ] || { echo "ERROR: $NAME has no config.tgz" >&2; exit 79; }

rclone copy "$SRC" "$REMOTE/$NAME" --checksum --retries 5 --low-level-retries 10
rclone cryptcheck "$SRC" "$REMOTE/$NAME" --one-way

# Only names this script creates are ever removed; each kind keeps its own count.
LIST="$(rclone lsf "$REMOTE" --dirs-only | sed 's|/$||')"
for spec in "daily:$KEEP_DAILY" "weekly:$KEEP_WEEKLY" "monthly:$KEEP_MONTHLY"; do
  kind="${spec%%:*}"; keep="${spec##*:}"
  mapfile -t OLD < <(grep -E "^$kind-[0-9]{8}T[0-9]{6}Z$" <<<"$LIST" | sort -r | tail -n "+$((keep + 1))")
  for d in "${OLD[@]}"; do
    [ -n "$d" ] || continue
    echo "purge $REMOTE/$d"
    rclone purge "$REMOTE/$d"
  done
done
echo "YANDEX_OK $REMOTE/$NAME"
