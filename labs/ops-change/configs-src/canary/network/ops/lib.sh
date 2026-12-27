# ops/lib.sh: sourced by the scripts in ops/. `run CMD ARGS...` prints the command, runs it, and appends one JSON
# line to the command log: {"t": <seconds since 1970>, "cmd": "...", "rc": <exit code>, "by": "<who>"}.
# The pipeline's runner (account ci on git) logs to /var/log/pyite/workflow-commands.jsonl as "workflow";
# set OPS_LOG and OPS_BY to log elsewhere or as someone else. A log that can't be written is skipped, never fatal.
OPS_LOG=${OPS_LOG:-/var/log/pyite/workflow-commands.jsonl}
OPS_BY=${OPS_BY:-workflow}

run() {
  printf '+ %s\n' "$*"
  "$@"
  local rc=$?
  jq -cn --argjson t "$(date +%s.%3N)" --arg cmd "$*" --argjson rc "$rc" --arg by "$OPS_BY" \
    '{t: $t, cmd: $cmd, rc: $rc, by: $by}' >> "$OPS_LOG" 2>/dev/null || true
  return $rc
}

# the edge router on the other side, its ISP's customer prefix, and the ISP's address on each edge
other_edge() { case $1 in edge1) echo edge2 ;; edge2) echo edge1 ;; esac; }
isp_prefix() { case $1 in edge1) echo 203.0.113.0/24 ;; edge2) echo 192.0.2.0/24 ;; esac; }
isp_addr()   { case $1 in edge1) echo 100.64.1.0 ;; edge2) echo 100.64.2.0 ;; esac; }
loopback()   { case $1 in edge1) echo 10.255.0.1 ;; edge2) echo 10.255.0.2 ;; esac; }
# the core behind each edge, and the next hops of that core's default route: through its edge, or the other core
core_of()    { case $1 in edge1) echo core1 ;; edge2) echo core2 ;; esac; }
edge_addr_from_core() { case $1 in edge1) echo 10.0.0.0 ;; edge2) echo 10.0.0.2 ;; esac; }
other_core_addr()     { case $1 in edge1) echo 10.0.0.5 ;; edge2) echo 10.0.0.4 ;; esac; }

# default_hop CORE: the next hop of CORE's default route
default_hop() {
  ssh -n "$1" "show ip route 0.0.0.0/0 json" 2>/dev/null |
    jq -r '[."0.0.0.0/0"[]? | select(.selected == true) | .nexthops[] | select(.active == true) | .ip][0] // empty' 2>/dev/null
}

# best_hop EDGE PREFIX: the next hop of EDGE's best BGP path to PREFIX (empty when it has none)
best_hop() {
  ssh -n "$1" "show bgp ipv4 unicast $2 json" 2>/dev/null |
    jq -r '[.paths[]? | select(.bestpath.overall == true) | .nexthops[0].ip][0] // empty' 2>/dev/null
}
