ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null
# a test key pair for this lab only: the automation account netops logs in to r1 with it
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACCkna7kdlRHBXcQZjnjaExYeyqJK/nzOwq3KdU2EXXHZwAAAJDbwH4128B+
NQAAAAtzc2gtZWQyNTUxOQAAACCkna7kdlRHBXcQZjnjaExYeyqJK/nzOwq3KdU2EXXHZw
AAAEA0X4N78KFCJf2guh0TnUyPBBgtahGgh82NRPH75X94YKSdruR2VEcFdxBmOeNoTFh7
Kokr+fM7Crcp1TYRdcdnAAAAC25ldG9wc0BjdHJsAQI=
-----END OPENSSH PRIVATE KEY-----
KEY
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKSdruR2VEcFdxBmOeNoTFh7Kokr+fM7Crcp1TYRdcdn netops@ci' > /root/.ssh/id_ed25519.pub
chmod 600 /root/.ssh/id_ed25519
printf 'Host 192.168.1.1 r1\n  HostName 192.168.1.1\n  User netops\n  StrictHostKeyChecking accept-new\n  BatchMode yes\n  ConnectTimeout 5\n  LogLevel ERROR\n' > /root/.ssh/config
mkdir -p /root/intent
cat > /usr/local/bin/frr-api <<'SH'
#!/bin/bash
# frr-api: a small model-driven client for FRR's management daemon (mgmtd), carried over SSH.
#   frr-api capabilities                        which YANG modules r1's daemons implement
#   frr-api get config|state|all XPATH          read running / operational / both, as YANG JSON
#   frr-api set OP XPATH [JSON|@file] [OP XPATH [JSON|@file] ...]
#                                               OP is merge, replace or delete (delete takes no JSON).
# A set is ONE transaction: every edit is staged in the candidate, then one commit. If any edit
# is refused, it aborts the candidate instead, so nothing is committed.
TARGET=${FRR_TARGET:-r1}
quote() { printf "'%s'" "$(printf %s "$1" | sed "s/'/'\\\\''/g")"; }
remote() {                       # remote CMD...  ->  ssh r1 "vtysh -c 'CMD' -c 'CMD' ..."
  local line=vtysh c
  for c in "$@"; do line+=" -c $(quote "$c")"; done
  ssh "$TARGET" "$line"
}
case $1 in
  capabilities) remote "show yang module zebra" "show yang module staticd" ;;
  get)
    case $2 in
      config) remote "show mgmt datastore-contents running xpath $3 json" ;;
      state)  remote "show mgmt get-data $3" ;;
      all)    remote "show mgmt get-data $3 with-config" ;;
      *) echo "usage: frr-api get config|state|all XPATH" >&2; exit 2 ;;
    esac ;;
  set)
    shift; cmds=("configure terminal file-lock")
    while [ $# -ge 2 ]; do
      op=$1 path=$2; shift 2
      if [ "$op" = delete ]; then cmds+=("mgmt edit delete $path"); continue; fi
      data=$1; shift
      case $data in @*) data=$(cat "${data#@}") || exit 1 ;; esac
      data=$(printf %s "$data" | jq -c .) || { echo "FAILED: not valid JSON, nothing sent" >&2; exit 1; }
      cmds+=("mgmt edit $op $path $data")
    done
    # Phase 1 stages the edits. vtysh carries on after a refused edit, so commit only when every
    # edit was accepted (vtysh printed nothing); otherwise drop the whole candidate.
    if out=$(remote "${cmds[@]}" 2>&1) && [ -z "$out" ]; then
      out=$(remote "configure terminal file-lock" "mgmt commit apply" 2>&1)
      [ -z "$out" ] && { echo "OK: committed (or nothing to change)"; exit 0; }
    fi
    printf '%s\n' "$out"
    remote "configure terminal file-lock" "mgmt commit abort" >/dev/null 2>&1
    echo "FAILED: candidate aborted, nothing committed"; exit 1 ;;
  *) sed -n '2,8p' "$0"; exit 2 ;;
esac
SH
chmod +x /usr/local/bin/frr-api

# --- configuration as code: the intent for r1's lo0, and the pipeline's scripts
mkdir -p /opt/netops/intent
cat > /opt/netops/intent/r1-lo0.json <<'JSON'
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "prod-loopback",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          }
        ],
        "enabled": true
      }
    }
  ]
}
JSON

cat > /opt/netops/diff.sh <<'SH'
#!/bin/bash
# diff.sh: compare r1's running lo0 with the intent file. Exit 0 and NO_DRIFT when they match.
set -o pipefail
INTENT=/opt/netops/intent/r1-lo0.json
canon() { jq -S '(.["frr-interface:interface"] // [{}])[0] | del(.name)'; }   # unwrap, drop the key, sort
LIVE=$(frr-api get config '/frr-interface:lib/interface[name="lo0"]' | sed 's/^(null)$/{}/' | canon) || exit 2
WANT=$(canon < "$INTENT") || exit 2
if diff -u --label "r1 running" --label "intent" <(printf '%s\n' "$LIVE") <(printf '%s\n' "$WANT"); then
  echo "NO_DRIFT"
else
  echo "DRIFT_DETECTED"; exit 1
fi
SH

cat > /opt/netops/validate.sh <<'SH'
#!/bin/bash
# validate.sh: after a change, is it really working? Zero drift AND the interfaces are up.
# FRR's YANG state has no oper-status leaf, so link status comes from show interface ... json.
set -o pipefail
status() { ssh -n r1 "vtysh -c 'show interface $1 json'" | jq -r --arg i "$1" '.[$i].operationalStatus // "down"'; }
LO0=$(status lo0); ETH2=$(status eth2)
# --state-only skips the drift check (after a rollback, the intent file is the change that failed)
if [ "$1" = --state-only ]; then DRIFT=skipped
elif /opt/netops/diff.sh >/dev/null; then DRIFT=none; else DRIFT=found; fi
if [ "$LO0" = up ] && [ "$ETH2" = up ] && [ "$DRIFT" != found ]; then
  echo "VALIDATION_PASS: lo0=$LO0 eth2=$ETH2 drift=$DRIFT"
else
  echo "VALIDATION_FAIL: lo0=$LO0 eth2=$ETH2 drift=$DRIFT"; exit 1
fi
SH

cat > /opt/netops/deploy.sh <<'SH'
#!/bin/bash
# deploy.sh: push the intent, validate the result, and roll back on its own if validation fails.
INTENT=/opt/netops/intent/r1-lo0.json
REPORT=/tmp/deploy-report.txt
last_commit() { ssh -n r1 "vtysh -c 'show mgmt commit-history'" | awk '$1 == "0" {print $2}'; }
BEFORE=$(last_commit)
echo "[1/4] Rollback point: r1 commit $BEFORE"
echo "[2/4] Pushing declarative intent to r1 (replace)..."
frr-api set replace '/frr-interface:lib/interface[name="lo0"]' @"$INTENT" || { echo "DEPLOY_FAILED: push refused" | tee "$REPORT"; exit 1; }
sleep 2   # give zebra a moment to apply it to the kernel
echo "[3/4] Running post-change validation..."
if /opt/netops/validate.sh; then
  echo "[4/4] Recording validation report..."
  echo "DEPLOY_VALIDATED $(date -u +%Y-%m-%dT%H:%M:%SZ) commit $(last_commit)" > "$REPORT"
else
  echo "[4/4] Validation failed: rolling r1 back to commit $BEFORE..."
  ssh -n r1 "vtysh -c 'configure terminal' -c 'mgmt rollback commit-id $BEFORE'"
  sleep 2
  if /opt/netops/validate.sh --state-only >/dev/null; then HEALTH=healthy; else HEALTH="STILL BROKEN, call a human"; fi
  echo "DEPLOY_ROLLED_BACK $(date -u +%Y-%m-%dT%H:%M:%SZ) to commit $BEFORE, r1 $HEALTH" > "$REPORT"
fi
cat "$REPORT"
grep -q DEPLOY_VALIDATED "$REPORT"
SH
chmod +x /opt/netops/*.sh
