#!/bin/sh
# Checks radvd.conf, then tells the running radvd to read it. radvd reads it as the
# user radvd and ends on a file it cannot use, so the check runs as that user too.
set -u

# root reads the PID, because /run can be closed to everybody else.
pid=${1:-$(cat /run/radvd.pid)}
[ -n "$pid" ] || exit 1
if [ "$(id -u)" -eq 0 ]; then
  rc=0
  said=$(su -s "$0" radvd "$pid" 2>&1) || rc=$?
  printf '%s\n' "$said" >&2
  # A refusal goes into the container's log too. radvd closes its own output to everybody
  # when it gives up root, so this takes the output of its helper, which stays root. The
  # user is checked, since the output of a process that is not root's can be any file.
  if [ "$rc" -ne 0 ] && helper=$(pgrep -P "$pid" -x radvd) \
    && awk '/^Uid:/ { exit ($2 || $3) }' "/proc/$helper/status"; then
    printf '%s\n' "$said" >>"/proc/$helper/fd/2"
  fi
  exit "$rc"
fi

rc=0
said=$(radvd --configtest --config=/etc/radvd/radvd.conf --username=radvd --logmethod=stderr_clean 2>&1) || rc=$?
printf '%s\n' "$said" >&2
# The check passes a file others may write to, but the next start of radvd does not.
case $said in
  *'Insecure file permissions'*) rc=1 ;;
esac
if [ "$rc" -ne 0 ]; then
  printf 'radvd was not reloaded and keeps its configuration\n' >&2
  exit 1
fi
kill -HUP "$pid"
