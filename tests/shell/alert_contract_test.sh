#!/usr/bin/env bash
# The alert contract lives outside ci_contract_test.sh because that file skips when
# the image build stage has no .github directory.
# SC2016: the backticked rule pattern is the literal extraction subject.
# shellcheck disable=SC2016
set -u

# shellcheck source-path=SCRIPTDIR
. "$(dirname -- "$0")/lib.sh"
new_workdir >/dev/null

# Derive the set because alert rules can be added or removed without updating this test.
patterns=$(sed -n 's/^[[:space:]]*|~ `\(.*\)` \[[0-9]\+[a-z]\]$/\1/p' "$REPO_ROOT/alerts/logql.yaml")
published_count=$(grep -c '^      - alert:' "$REPO_ROOT/alerts/logql.yaml" || true)
pattern_count=$(printf '%s\n' "$patterns" | grep -c . || true)
union=$(printf '%s\n' "$patterns" | tr '\n' '|')
union=${union%|}

rule_set_valid=1
if [ -z "$patterns" ] || [ "$pattern_count" -ne "$published_count" ]; then
  no "published alert pattern extraction" "patterns=$pattern_count, alerts=$published_count"
  rule_set_valid=0
fi
case "$union" in
  '' | '|'* | *'||'* | *'|')
    no "published alert pattern union" "invalid union shape: '$union'"
    rule_set_valid=0
    ;;
  *)
    ok "the published alert patterns form a non-empty ERE without an empty alternative"
    ;;
esac

# Use binary rodata because adjacent C literals do not preserve the published source fragment.
# Use full format strings so a shared substring cannot satisfy an unrelated binding.
anchors=$(
  cat <<'EOF'
IPv6 forwarding seems to be disabled, but continuing anyway
IPv6 forwarding on interface seems to be disabled, but continuing anyway
received icmpv6 RA packet with non-linklocal source address
exiting, permissions on conf_file invalid
exiting, failed to read config file
%s not found: %s
interface %s does not exist or is not set up properly (setup_iface=%d)
unable to drop root privileges
can't create socket(AF_INET6): %s
unable to open pid file, %s: %s
unable to lock pid file, %s: %s
input in flex scanner failed
MinRtrAdvInterval for %s (%.2f) must be at least %.2f but no more than 3/4 of MaxRtrAdvInterval (%.2f)
MaxRtrAdvInterval for %s (%.2f) must be between %.2f and %d
AdvLinkMTU for %s (%u) must be zero or between %u and %u
AdvReachableTime for %s (%u) must not be greater than %u
AdvHomeAgentFlag for %s must be set with HomeAgentInfo
AdvValidLifetime for %s (%u) must be greater than or equal to AdvPreferredLifetime for
invalid prefix length in %s, line %d
invalid route prefix length in %s, line %d
EOF
)

# What radvd-reload writes itself, which the suite reads in the script.
own='radvd was not reloaded and keeps its configuration'
if grep -qF -- "$own" "$REPO_ROOT/radvd-reload.sh" /usr/local/bin/radvd-reload 2>/dev/null; then
  ok "radvd-reload writes the line its alert reads"
else
  no "the line of radvd-reload" "neither the script here nor the one in the image writes: $own"
fi

# Both directions between the published rules and their bindings read only text, so
# they run wherever the suite runs; only the anchors' presence in the binary needs the image.
if [ "$rule_set_valid" -eq 1 ]; then
  selection_failures=$(while IFS= read -r anchor; do
    if ! printf '%s\n' "$anchor" | grep -Eq -- "$union"; then
      printf 'alerts/logql.yaml patterns do not select anchor: %s\n' "$anchor"
    fi
  done <<<"$anchors"$'\n'"$own")

  completeness_failures=$(printf '%s\n' "$union" | tr '|' '\n' | while IFS= read -r alternative; do
    if printf '%s\n' "$anchors" "$own" | grep -Eq -- "$alternative"; then
      continue
    fi
    printf 'published alternative has no string of radvd: %s\n' "$alternative"
  done)

  binding_failures="${selection_failures}${selection_failures:+$'\n'}${completeness_failures}"
  if [ -z "$binding_failures" ]; then
    ok "every published alert alternative is bound to a radvd anchor, and every anchor is selected"
  else
    no "published alert binding" "$(printf '%s' "$binding_failures" | tr '\n' '|')"
  fi
else
  no "published alert binding" "the published rule derivation is invalid"
fi

if [ -x /usr/sbin/radvd ]; then
  rodata_failures=$(while IFS= read -r anchor; do
    if ! grep -aFq "$anchor" /usr/sbin/radvd; then
      printf 'shipped binary missing anchor: %s\n' "$anchor"
    fi
  done <<<"$anchors")
  if [ -z "$rodata_failures" ]; then
    ok "every radvd anchor is present in the shipped radvd binary"
  else
    no "shipped radvd anchors" "$(printf '%s' "$rodata_failures" | tr '\n' '|')"
  fi
else
  skip "every radvd anchor is present in the shipped radvd binary" "/usr/sbin/radvd is absent outside the image build stage"
fi

report
