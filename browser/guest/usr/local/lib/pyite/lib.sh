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
  rm -rf "${N:?}"/* /etc/netns
}

M=0
node() {   # node <name> <host|frr>
  mkdir -p "$N/$1/root" "/etc/netns/$1"
  echo "$1" > "/etc/netns/$1/hostname"
  echo "$2" > "$N/$1/kind"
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
}

link() {   # link <a> <a_if> <b> <b_if>
  L=$((L+1)); a=pyxa$L; b=pyxb$L   # temporary names: two nodes may both have an eth1
  ip link add "$a" type veth peer name "$b"
  ip link set "$a" netns "$1"; ip link set "$b" netns "$3"
  ip -n "$1" link set "$a" name "$2"; ip -n "$3" link set "$b" name "$4"
  ip -n "$1" link set "$2" up; ip -n "$3" link set "$4" up
}

names() {   # names <file>: the lab's PYITE_NAMES table becomes every node's /etc/hosts
  for d in "$N"/*/; do
    n=$(basename "$d")
    { printf '127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n'
      grep -qE "[[:space:]]$n([[:space:]]|\$)" "$1" 2>/dev/null || printf '127.0.1.1 %s\n' "$n"
      cat "$1" 2>/dev/null; } > "/etc/netns/$n/hosts"
  done
}

host_init() {   # host_init <node> <script>: the node's configs/<node>.sh, run with bash as the clab exec does
  nx "$1" bash "$2" >>"$LOG/$1.log" 2>&1
}

frr_init() {   # frr_init <node> <frr.conf> "<daemons>": zebra, mgmtd and the lab's daemons, then the config
  d=$N/$1
  mkdir -p "$d/frr-etc" "$d/frr-run"
  cp "$2" "$d/frr-etc/frr.conf"
  printf 'service integrated-vtysh-config\nhostname %s\n' "$1" > "$d/frr-etc/vtysh.conf"
  chown -R frr:frr "$d/frr-etc" "$d/frr-run"
  nx "$1" sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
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
