# The browser lab runtime: what containerlab and Docker do on the installed PYITE, done with plain Linux in
# one VM. Every lab node is a network namespace (`nx <node> …` runs in it); every link is a veth pair.
# browser/build.py writes each lab's up.sh from its .clab.yml, and up.sh calls these functions.
N=/var/lib/pyite/nodes
L=0
LOG=/var/log/pyite
mkdir -p $LOG

lab_reset() {   # stop every node of the lab running before (one lab at a time in the VM)
  term_off
  for n in $(ip netns list 2>/dev/null | cut -d' ' -f1); do
    for p in $(ip netns pids "$n" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
    ip netns del "$n" 2>/dev/null
  done
  for d in "$N"/*; do [ -d "$d" ] && umount -l "$d"/* 2>/dev/null; done
  rm -rf "${N:?}"/*
}

M=0
node() {   # node <name> <host|frr>
  # a container's own files: every node gets its own /etc, /var/log, /var/lib/misc, /tmp, /run and /srv
  # (nodeinit binds them), so two nodes running the same server (dnsmasq, nsd, …) don't share its files
  d=$N/$1
  [ -d $N/.etc ] || cp -a /etc $N/.etc
  mkdir -p "$d/root" "$d/var-log/pyite" "$d/var-lib-misc" "$d/tmp" "$d/run" "$d/srv"
  [ "$2" = frr ] && mkdir -p "$d/frr-etc" "$d/frr-run"
  cp -a $N/.etc "$d/etc"
  cp -a $N/.run/. "$d/run/"
  chmod 1777 "$d/tmp"
  echo "$1" > "$d/etc/hostname"
  echo "$2" > "$d/kind"
  ip netns add "$1"
  ip -n "$1" link set lo up
  # eth0 on the management network, as containerlab gives every node (172.20.20.0/24, no default route:
  # the lab's own exec lines remove Docker's). The workbooks mention it, so the browser lab has it too.
  ip link show pyite-mgmt >/dev/null 2>&1 || { ip link add pyite-mgmt type bridge; ip addr add 172.20.20.1/24 dev pyite-mgmt; ip link set pyite-mgmt up; }
  M=$((M+1))
  ip link add "mg$M" type veth peer name "pyxm$M"
  ip link set "mg$M" master pyite-mgmt up
  ip link set "pyxm$M" netns "$1"
  ip -n "$1" link set "pyxm$M" name eth0
  ip -n "$1" addr add "172.20.20.$((M+1))/24" dev eth0
  ip -n "$1" link set eth0 up
  # the node's PID 1: its own PID, mount and hostname namespaces, held open for nx (nsenter)
  setsid ip netns exec "$1" /usr/bin/unshare -f -p -m -u --mount-proc /usr/local/lib/pyite/nodeinit "$1" </dev/null >>"$LOG/$1.log" 2>&1 &
  i=0
  while [ $i -lt 100 ]; do
    for p in $(ip netns pids "$1" 2>/dev/null); do
      grep -qE '^NSpid:.*[[:space:]]1$' "/proc/$p/status" 2>/dev/null && grep -q tini "/proc/$p/comm" 2>/dev/null && { echo "$p" > "$d/pid"; return 0; }
    done
    sleep 0.05; i=$((i+1))
  done
  echo "node $1: nodeinit did not start" >&2; return 1
}

link() {   # link <a> <a_if> <b> <b_if>
  L=$((L+1)); a=pyxa$L; b=pyxb$L   # temporary names: two nodes may both have an eth1
  ip link add "$a" mtu 9500 type veth peer name "$b" mtu 9500   # containerlab's default link MTU (#2859)
  ip link set "$a" netns "$1"; ip link set "$b" netns "$3"
  ip -n "$1" link set "$a" name "$2"; ip -n "$3" link set "$b" name "$4"
  ip -n "$1" link set "$2" up; ip -n "$3" link set "$4" up
}

names() {   # names <file>: the lab's PYITE_NAMES table becomes every node's /etc/hosts
  for d in "$N"/*/; do
    n=$(basename "$d"); [ -f "$d/kind" ] || continue
    { printf '127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n'
      grep -qE "[[:space:]]$n([[:space:]]|\$)" "$1" 2>/dev/null || printf '127.0.1.1 %s\n' "$n"
      cat "$1" 2>/dev/null; } > "$d/etc/hosts"
  done
}

node_env() {   # node_env <node> <file>: the node's environment (enter reads it), as Docker sets it
  cp "$2" "$N/$1/env"
}

host_start() {   # host_start <node>: the host image's CMD, nf-services, left running in the node
  nx "$1" setsid nf-services </dev/null >>"$LOG/$1.log" 2>&1 &
}

host_ready() {   # host_ready <node>…: wait until each host's nf-services listens (#2851, #2885), 60 s in all
  # nf-services runs in the background and a fresh VM takes a while to start python's http.server and the rest:
  # a step right after the lab starts (a series' earlier labs, a check) must find them listening, as in clab
  t=$(( $(date +%s) + 60 ))
  for n in "$@"; do
    nx "$n" sh -c 'ports="5201 $(printf %s "${NF_LISTEN:-}" | tr , "\n" | sed -n "s/^tcp://p")"
      while [ "$(date +%s)" -lt "$1" ]; do
        l=$(ss -Hltn 2>/dev/null | awk "{print \$4}"); ok=1
        for p in $ports; do printf "%s\n" "$l" | grep -qE ":$p\$" || { ok=0; break; }; done
        [ $ok = 1 ] && exit 0; sleep 0.5
      done; echo "host_ready: $PYITE_NODE: not listening on all of $ports after 60 s" >&2' _ "$t" >>"$LOG/$n.log" 2>&1
  done
}

host_init() {   # host_init <node> <script>: the node's configs/<node>.sh, run with bash as the clab exec does
  nx "$1" bash "$2" >>"$LOG/$1.log" 2>&1
}

frr_init() {   # frr_init <node> <frr.conf> "<daemons>": zebra, mgmtd and the lab's daemons, then the config
  d=$N/$1
  cp "$2" "$d/frr-etc/frr.conf"
  printf 'service integrated-vtysh-config\nhostname %s\n' "$1" > "$d/frr-etc/vtysh.conf"
  chown -R frr:frr "$d/frr-etc" "$d/frr-run"
  nx "$1" sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
  nx "$1" lldpd -I '*,!eth0,!lo' -M 4 >/dev/null 2>&1   # as images/frr/pyite-start.sh: lldpd alongside FRR
  for x in mgmtd zebra $3; do
    nx "$1" /usr/lib/frr/$x -d -u frr -g frr -A 127.0.0.1 --log file:$LOG/$1-$x.log >>"$LOG/$1.log" 2>&1
  done
}

frr_load() {   # frr_load <node>: apply frr.conf once every daemon is up (vtysh -b, as frrinit does)
  i=0
  while [ $i -lt 50 ] && ! nx "$1" vtysh -c 'show version' >/dev/null 2>&1; do sleep 0.2; i=$((i+1)); done
  nx "$1" vtysh -b >>"$LOG/$1.log" 2>&1
}

node_exec() {   # node_exec <node> <command>: a clab `exec:` line
  nx "$1" sh -c "$2" >>"$LOG/$1.log" 2>&1
}

term_to() {   # term_to <N> <node> <shell|cli>: point the learner's terminal N (serial N) at a node; no node: close it
  if [ -n "$2" ]; then echo "$2 $3" > "/run/pyite-term.$1"; else rm -f "/run/pyite-term.$1"; fi
  p=$(cat "/run/pyite-term.$1.pid" 2>/dev/null)
  [ -n "$p" ] && { pkill -KILL -P "$p" 2>/dev/null; kill -KILL "$p" 2>/dev/null; }   # HUP is ignored under term.sh
  true
}

term_off() {   # every terminal: close
  for t in 1 2; do term_to $t; done
}
