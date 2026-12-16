#!/usr/bin/env bash
# Run real switch logic with isolated fake docker, network, lock and clock.
set -euo pipefail
export TAKT_NGINX_DIR
TAKT_NGINX_DIR=$(mktemp -d)
d=$TAKT_NGINX_DIR
trap 'rm -rf "$d"' EXIT
switch="$(dirname "$0")/server-switch-slot.sh"
echo blue >"$d/active-slot"
echo blue >"$d/worker"
flock() { :; }
sleep() { :; }
curl() {
  if [[ ${!#} == */login ]]; then echo 200; else echo 401; fi
}
docker() {
  local d=$TAKT_NGINX_DIR
  case "$1" in
    inspect)
      if [[ "$3" == *Health* ]]; then
        [[ "$4" != "${DOWN:-}" ]] && echo healthy || echo unhealthy
      elif [[ "$4" == takt-backend ]]; then cat "$d/worker"
      else echo "${4##*-}"; fi;;
    compose)
      if [[ -n ${TAKT_WORKER_SLOT:-} ]]; then echo "$TAKT_WORKER_SLOT" >"$d/worker"; fi;;
    exec)
      if [[ "$*" == *reload* && -f "$d/fail" ]]; then rm "$d/fail"; return 1; fi;;
  esac
}
export -f flock sleep curl docker
assert_slot() {
  [[ $(cat "$d/active-slot") == "$1" && $(cat "$d/worker") == "$1" ]]
  grep -q "backend-$1:" "$d/active-upstreams.conf"
  grep -q "frontend-$1:" "$d/active-upstreams.conf"
}
touch "$d/fail"
if "$switch" auto --build; then exit 1; fi
assert_slot blue
"$switch" auto --build
assert_slot green
export DOWN=takt-backend-green
"$switch" watch
"$switch" watch
assert_slot green
"$switch" watch
assert_slot blue
[[ ! -e "$d/standby" ]]
unset DOWN
echo blue >"$d/pending"
echo green >"$d/worker"
"$switch" watch
assert_slot blue
echo "Switch tests passed"
