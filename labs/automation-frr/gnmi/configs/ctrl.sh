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
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKSdruR2VEcFdxBmOeNoTFh7Kokr+fM7Crcp1TYRdcdn netops@ctrl' > /root/.ssh/id_ed25519.pub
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
