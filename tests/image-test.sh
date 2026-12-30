#!/usr/bin/env bash
# The container of docs/hardening.md from start to stop: radvd is its own process, a
# reload keeps it running, and a file it could not use never reaches it.
# Usage: tests/image-test.sh [IMAGE] (default: docker-radvd:smoke)
# No container here has a network, so no advertisement leaves it. What reaches the
# wire is tests/image-smoke.conf's part.
set -euo pipefail

IMAGE="${1:-docker-radvd:smoke}"
ID="smoke-radvd-$$"
conf=$(mktemp -d)
chmod 755 "$conf"

cleanup() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    docker logs "$ID" 2>&1 | tail -40 >&2 || true
  fi
  docker rm -f "$ID" >/dev/null 2>&1 || true
  rm -rf "$conf"
}
trap 'exit 143' TERM HUP
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# config INTERFACE MODE -- a good radvd.conf. The interface is never there, so radvd
# names it in its log, which shows which file it has read.
config() {
  printf 'interface %s {\n  AdvSendAdvert on;\n  prefix 2001:db8::/64 { };\n};\n' "$1" >"$conf/radvd.conf"
  chmod "$2" "$conf/radvd.conf"
}

# logged COUNT TEXT -- waits up to 10s until the log holds TEXT COUNT times.
logged() {
  local n
  for _ in $(seq 1 20); do
    n=$(docker logs "$ID" 2>&1 | grep -cF -- "$2") || true
    [ "$n" -eq "$1" ] && return 0
    sleep 0.5
  done
  fail "the log holds \"$2\" $n times, want $1"
}

# start DOCKER_ARG... IMAGE [RADVD_ARG...]
start() {
  docker rm -f "$ID" >/dev/null 2>&1 || true
  docker run -d --name "$ID" --network none -v "$conf:/etc/radvd:ro" "$@" >/dev/null
  refusals=0
  logged 1 'eth0 not found'
}

# refused WHAT WHY -- the command says no, and prints WHY in radvd's own words. The log
# gets the same.
refused() {
  local said
  if said=$(docker exec "$ID" radvd-reload 2>&1); then
    fail "radvd-reload takes $1"
  fi
  grep -qF -- "$2" <<<"$said" || fail "radvd-reload refuses $1 and does not say \"$2\": $said"
  refusals=$((refusals + 1))
  logged "$refusals" 'radvd was not reloaded and keeps its configuration'
  grep -qF -- "$2" <<<"$(docker logs "$ID" 2>&1)" || fail "the log does not say \"$2\" of $1"
  printf 'refused: %s\n' "$1"
}

config eth0 644
start --read-only --tmpfs /run:size=1m,mode=0700 --cap-drop ALL --cap-add NET_RAW --cap-add SETUID --cap-add SETGID \
  --security-opt no-new-privileges:true "$IMAGE"
grep -Eq '^ *1 +radvd +radvd$' <<<"$(docker exec "$ID" ps -o pid,user,comm)" \
  || fail 'process 1 is not radvd as the user radvd'

config eth1 644
docker exec "$ID" radvd-reload || fail 'radvd-reload refuses a good file'
logged 1 'eth1 not found'

config eth2 600
refused 'a file the user radvd may not read' "can't open /etc/radvd/radvd.conf"
config eth2 666
refused 'a file everyone may write to' 'writable by others'
config eth2 644
printf 'interface eth3 {\n' >>"$conf/radvd.conf"
refused 'a broken file' 'error: syntax error'
config eth4 644
docker exec "$ID" radvd-reload || fail 'radvd is gone after the refused files'
logged 1 'eth4 not found'
logged 0 'eth2 not found'

docker stop -t 8 "$ID" >/dev/null
rc=$(docker inspect -f '{{.State.ExitCode}}' "$ID")
[ "$rc" = 0 ] || fail "docker stop ends radvd with $rc, want 0"
# One for the stop and none for the two reloads: a reload takes no route away.
logged 1 'sending stop adverts'

config eth0 644
start -e RADVD_DEBUG_LEVEL=3 "$IMAGE"
logged 1 'initializing privsep'
start -e RADVD_DEBUG_LEVEL=3 "$IMAGE" --debug=0
logged 0 'initializing privsep'
config eth2 600
refused 'an unreadable file in the default container' "can't open /etc/radvd/radvd.conf"

# With Docker's init, radvd is not process 1. Its own options follow the image.
config eth0 644
start --init "$IMAGE" --debug=3
logged 1 'initializing privsep'
config eth1 644
docker exec "$ID" radvd-reload || fail 'radvd-reload fails under init: true'
logged 1 'eth1 not found'
config eth2 600
refused 'an unreadable file under init: true' "can't open /etc/radvd/radvd.conf"

# A process of the user radvd that has the helper's name: root leaves its output alone.
# Without SYS_PTRACE the kernel already keeps root from opening it.
config eth0 644
start --cap-add SYS_PTRACE "$IMAGE"
config eth2 600
docker exec -d -u radvd "$ID" sh -c 'printf "#!/bin/sh\nsleep 60\n" >/tmp/radvd
  chmod +x /tmp/radvd
  echo untouched >/tmp/out
  echo $$ >/tmp/pid
  /tmp/radvd 2>>/tmp/out
  exit'
for _ in $(seq 1 20); do
  docker exec "$ID" sh -c 'pgrep -P "$(cat /tmp/pid)" -x radvd' >/dev/null 2>&1 && break
  sleep 0.5
done
docker exec "$ID" sh -c 'pgrep -P "$(cat /tmp/pid)" -x radvd' >/dev/null || fail 'the false helper does not run'
if docker exec "$ID" sh -c 'radvd-reload "$(cat /tmp/pid)"' >/dev/null 2>&1; then
  fail 'radvd-reload takes an unreadable file'
fi
[ "$(docker exec "$ID" cat /tmp/out)" = untouched ] || fail 'root wrote into the output of a false helper'
printf 'refused: the output of a false helper\n'

printf 'radvd image test: ok\n'
