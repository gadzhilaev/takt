#!/usr/bin/env bash
# Only backward-compatible migrations are allowed while slots share data.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
dir=${TAKT_NGINX_DIR:-/etc/takt/nginx}
edge=${TAKT_NGINX_CONTAINER:-gadzhilaev-nginx-1}
action=${1:-}
[[ $# -le 2 && ( $# == 1 || ${2:-} == --build ) ]] || exit 2
exec 9>"$dir/slot-switch.lock"
flock -n 9 || exit 75
old=$(cat "$dir/active-slot")
case "$old" in blue) other=green;; green) other=blue;; *) exit 2;; esac
slots=(docker compose --env-file "$ROOT/.env" -f deploy/docker-compose.bluegreen.yml)
prod=(docker compose --env-file "$ROOT/.env" -f deploy/docker-compose.prod.yml -f deploy/worker.yml)

save() {
  local tmp
  tmp=$(mktemp "$dir/$1.XXXXXX") || return 1
  printf '%s\n' "$2" >"$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$dir/$1"
}
healthy() {
  [[ $(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null) == healthy ]]
}
ready() {
  local code
  code=$(docker exec "$1" curl -sS -o /dev/null -w '%{http_code}' --max-time 6 http://localhost:8000/health/ready) || return 1
  # The previous release only has /health. Retain rollback during the upgrade.
  # Unknown paths on the old MCP mount return 401 instead of 404.
  if [[ "$code" == 404 || "$code" == 401 ]] &&
    docker exec "$1" test ! -f /app/app/services/job_health.py; then
    docker exec "$1" curl -fsS --max-time 5 http://localhost:8000/health >/dev/null
  else
    [[ "$code" == 200 ]]
  fi
}
pair() {
  healthy "takt-backend-$1" && healthy "takt-frontend-$1" &&
    ready "takt-backend-$1" &&
    docker exec "takt-frontend-$1" node -e "fetch('http://127.0.0.1:3000/login',{signal:AbortSignal.timeout(5000)}).then(r=>process.exit(r.status===200?0:1))"
}
worker_ok() {
  local image
  image=$(docker inspect -f '{{.Image}}' "takt-backend-$1") &&
    healthy takt-backend && ready takt-backend && [[ $(docker inspect -f '{{.Image}}' takt-backend) == "$image" ]]
}
public_ok() {
  [[ $(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 https://taktapp.ru/login) == 200 ]] &&
    [[ $(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 https://taktapp.ru/api/v1/auth/me) == 401 ]]
}
activate() {
  local slot=$1 image
  image=$(docker inspect -f '{{.Image}}' "takt-backend-$slot") || return 1
  docker tag "$image" "takt-backend:$slot" || return 1
  TAKT_WORKER_SLOT=$slot "${prod[@]}" up -d --no-deps --no-build --wait --wait-timeout 120 backend || return 1
  worker_ok "$slot" || return 1
  save active-upstreams.conf "upstream takt_api { server takt-backend-$slot:8000; }
upstream takt_web { server takt-frontend-$slot:3000; }" &&
    docker exec "$edge" nginx -t &&
    docker exec "$edge" nginx -s reload
}
verify() {
  for _ in 1 2 3; do
    sleep 3
    if pair "$1" && worker_ok "$1" && public_ok; then return 0; fi
  done
  return 1
}
restore() {
  echo "Restoring $old including worker" >&2
  activate "$old" && verify "$old" && save active-slot "$old" &&
    rm -f "$dir/pending" "$dir/standby" "$dir/failures"
}
if [[ -f "$dir/pending" ]]; then
  old=$(cat "$dir/pending")
  [[ "$old" == blue || "$old" == green ]] || exit 2
  restore
  exit 0
fi
recover_standby() {
  local slot=$1
  echo "Restoring standby $slot from saved images" >&2
  for component in frontend backend; do
    docker tag "takt-$component:previous-$slot" "takt-$component:$slot" || return 1
  done
  "${slots[@]}" up -d --no-build --wait --wait-timeout 240 "backend-$slot" "frontend-$slot" &&
    pair "$slot" && save standby "$slot" && rm -f "$dir/preparing"
}
if [[ -f "$dir/preparing" ]]; then
  [[ $(cat "$dir/preparing") == "$other" ]] || exit 2
  recover_standby "$other"
  exit 0
fi
case "$action" in
  watch)
    [[ $# == 1 ]] || exit 2
    if pair "$old" && worker_ok "$old"; then
      rm -f "$dir/failures"
      if ! public_ok; then
        echo "Edge probe failed with healthy local services. Check DNS, TLS and nginx." >&2
        exit 1
      fi
      exit 0
    fi
    n=$(cat "$dir/failures" 2>/dev/null || echo 0)
    save failures "$((n+1))"
    (( n >= 2 )) || exit 0
    [[ -f "$dir/standby" && $(cat "$dir/standby") == "$other" ]] || exit 1
    ;;
  auto) [[ $# == 2 ]] || exit 2;;
  blue|green) [[ "$action" == "$other" ]] || exit 2;;
  *) exit 2;;
esac
if [[ $# == 2 ]]; then
  pair "$old"
  public_ok
  if [[ -f "$dir/standby" && $(cat "$dir/standby") == "$other" ]] && pair "$other"; then
    for component in frontend backend; do
      original=$(docker inspect -f '{{.Image}}' "takt-$component-$other")
      docker tag "$original" "takt-$component:previous-$other"
    done
    save preparing "$other"
    trap 'trap - EXIT; recover_standby "$other" || echo "Standby recovery pending" >&2; exit 1' EXIT
  fi
  "${slots[@]}" build --pull=false "backend-$other" "frontend-$other"
  rm -f "$dir/standby"
  "${slots[@]}" run --rm --no-deps "backend-$other" alembic upgrade head
  "${slots[@]}" up -d --no-build --wait --wait-timeout 240 "backend-$other" "frontend-$other"
fi
pair "$other"
trap - EXIT
rm -f "$dir/preparing"
save pending "$old"
trap 'trap - EXIT; restore || echo "CRITICAL: recovery pending" >&2; exit 1' EXIT
activate "$other"
verify "$other"
save active-slot "$other"
if [[ "$action" == watch ]]; then
  rm -f "$dir/standby"
else
  save standby "$old"
fi
rm -f "$dir/failures" "$dir/pending"
trap - EXIT
echo "Active slot $other (was $old)"
