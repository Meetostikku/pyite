#!/bin/sh
# Static RP next-hop tracking at startup (Gitea #346, first seen in #146). Runs once on every FRR node,
# from the frr kind's exec in images.yaml. FRR 10.4's pimd sometimes loses its registration of a static
# RP's address with zebra's next-hop tracking while FRR loads its config: `show ip pim nexthop` keeps an
# empty entry, `show ip nht` has none, rp-info shows OIF Unknown, and (*,G) joins toward the RP stay
# NotJoined. A BSR mapping to the same address later reuses the broken entry. Removing and re-adding the
# static RP registers the address again.
#
# The RPs come from the node's startup config (`rp <addr> ...` under `router pim`, or the older global
# `ip pim rp <addr> ...`), so a node without one exits at once. For each RP: wait until pimd has it, and
# if zebra isn't tracking the address a few seconds later, re-apply the RP's lines as they are in the
# running config then (a learner's change since startup is kept). IPv4, default VRF.
# Runs in the background: deploy doesn't wait for it.
CONF=/etc/frr/frr.conf

rps() {   # static RP addresses in the startup config
  awk '
    /^router pim( |$)/ && !/vrf/ { inpim = 1; next }
    /^[^ !]/ { inpim = 0 }
    inpim && $1 == "rp" && $2 ~ /^[0-9.]+$/ { print $2 }
    /^ip pim rp [0-9.]+/ { print $4 }
  ' "$CONF" 2>/dev/null | sort -u
}

if [ "$1" = rps ]; then   # `pyite-rp-nht.sh rps <frr.conf>`: list a config's static RPs (labctl's tests)
  CONF=$2; rps
  exit
fi
[ -n "$(rps)" ] || exit 0
if [ "$1" != bg ]; then
  setsid sh "$0" bg </dev/null >/tmp/pyite-rp-nht.log 2>&1 &
  exit 0
fi

lines() {   # the running config's `rp <addr> ...` lines under router pim (default VRF)
  vtysh -c 'show running-config' 2>/dev/null | awk -v a="$1" '
    /^router pim( |$)/ && !/vrf/ { inpim = 1; next }
    /^[^ !]/ { inpim = 0 }
    inpim && $1 == "rp" && $2 == a { sub(/^ +/, ""); print }'
}

for rp in $(rps); do
  re=$(printf '%s' "$rp" | sed 's/\./\\./g')
  i=0
  until vtysh -c 'show ip pim rp-info' 2>/dev/null | grep -q "^ *$re "; do
    i=$((i + 1))
    [ "$i" -ge 90 ] && continue 2   # never showed up: nothing to fix
    sleep 1
  done
  for try in 1 2 3 4 5; do
    sleep 3
    vtysh -c 'show ip nht' 2>/dev/null | grep -qx "$re" && break
    cur=$(lines "$rp")
    [ -n "$cur" ] || break   # removed since startup
    set -- -c 'configure terminal' -c 'router pim'
    while IFS= read -r l; do set -- "$@" -c "no $l"; done <<EOF
$cur
EOF
    while IFS= read -r l; do set -- "$@" -c "$l"; done <<EOF
$cur
EOF
    vtysh "$@" -c 'end' >/dev/null 2>&1
    echo "pyite-rp-nht: re-registered static RP $rp (try $try)" >&2
  done
done
