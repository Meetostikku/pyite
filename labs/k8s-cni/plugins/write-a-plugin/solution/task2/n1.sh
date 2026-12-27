#!/usr/bin/env bash
# Task 2: install the plugin as /opt/cni/bin/pyite-cni and make it n1's only network, pyite (cniVersion 1.1.0,
# so containerd also sends STATUS), then start pod hello on it.
set -euo pipefail
cat >/opt/cni/bin/pyite-cni <<'PLUGIN'
#!/usr/bin/env bash
# pyite-cni: a whole CNI plugin in bash (CNI spec 1.1), routed like Calico: no bridge, one veth per pod,
# a /32 for the pod, a host route to it, and the pod's default route via the link-local 169.254.1.1, which
# the host's end answers with proxy ARP. The network configuration arrives on stdin; the rest in CNI_* variables.
#   {"cniVersion": "1.1.0", "name": "pyite", "type": "pyite-cni", "subnet": "10.42.0.0/24", "mtu": 1500}
set -uo pipefail
conf=$(cat)
arg() { tr ';' '\n' <<<"${CNI_ARGS:-}" | sed -n "/^$1=/{s///p;q;}"; }   # one KEY=value from CNI_ARGS (the first)
pod="$(arg K8S_POD_NAMESPACE)/$(arg K8S_POD_NAME)"; [ "$pod" = / ] && pod=-
log() { echo "$(date +%T) ${CNI_COMMAND:-} ${CNI_CONTAINERID:--} $pod $*" >>/var/log/pyite-cni.log; }
ver=$(jq -r '.cniVersion // "1.1.0"' <<<"$conf" 2>/dev/null); [ -n "$ver" ] || ver=1.1.0
fail() {  # an error result on stdout and exit 1 (spec: codes 1-99 are the spec's, 100 and up the plugin's)
  log "error $1: $2"
  jq -cn --arg v "$ver" --argjson c "$1" --arg m "$2" '{cniVersion: $v, code: $c, msg: $m}'; exit 1
}
state=/var/lib/pyite-cni          # one file per pod: its address, named after the container id
mkdir -p "$state"
# every operation but VERSION needs a version this plugin speaks (1.0.0 dropped ips[].version, which 0.4.0 needs)
[ "${CNI_COMMAND:-}" = VERSION ] || case "$ver" in 1.0.0|1.1.0) ;; *) fail 1 "cniVersion $ver is not 1.0.0 or 1.1.0" ;; esac

case "${CNI_COMMAND:-}" in
VERSION)
  jq -cn --arg v "$ver" '{cniVersion: $v, supportedVersions: ["1.0.0", "1.1.0"]}'; exit 0 ;;
ADD)
  subnet=$(jq -r '.subnet // empty' <<<"$conf"); [ -n "$subnet" ] || fail 7 "no subnet in the network configuration"
  mtu=$(jq -r '.mtu // 1500' <<<"$conf")   # both ends of the veth get it
  base=${subnet%.*/*}               # 10.42.0.0/24 -> 10.42.0 (a /24 is all this plugin knows)
  host="cni${CNI_CONTAINERID:0:11}" # host-side veth name, at most 15 characters
  exec 9>"$state/.lock"; flock 9   # one ADD at a time picks an address
  ip=""
  for n in $(seq 10 250); do
    grep -qx "$base.$n" "$state"/* 2>/dev/null || { ip="$base.$n"; break; }
  done
  [ -n "$ip" ] || fail 100 "no free address in $subnet"
  echo "$ip" >"$state/$CNI_CONTAINERID"
  flock -u 9
  { ip link add "$host" type veth peer name tmp-"$$" && ip link set "$host" mtu "$mtu" &&
    ip link set tmp-"$$" mtu "$mtu"; } || fail 101 "cannot make a veth pair with mtu $mtu"
  cmac=$(cat /sys/class/net/tmp-"$$"/address)   # read it here: inside the pod, /sys would still be n1's
  ip link set tmp-"$$" netns "$CNI_NETNS"
  ip -n "$(basename "$CNI_NETNS")" link set tmp-"$$" name "$CNI_IFNAME" 2>/dev/null ||
    nsenter --net="$CNI_NETNS" ip link set tmp-"$$" name "$CNI_IFNAME"
  nsenter --net="$CNI_NETNS" sh -c "ip link set lo up; ip link set $CNI_IFNAME up;
    ip addr add $ip/32 dev $CNI_IFNAME;
    ip route add 169.254.1.1 dev $CNI_IFNAME scope link; ip route add default via 169.254.1.1 dev $CNI_IFNAME"
  ip link set "$host" up
  sysctl -qw "net.ipv4.conf.$host.proxy_arp=1" "net.ipv4.conf.$host.forwarding=1"
  ip route replace "$ip/32" dev "$host" scope link
  hmac=$(cat "/sys/class/net/$host/address")
  log "$ip on $host"
  # the result: both ends of the veth (the pod's with its sandbox), the address on interface 1, and the route
  jq -n --arg v "$ver" --arg h "$host" --arg hm "$hmac" --arg c "$CNI_IFNAME" --arg cm "$cmac" \
        --arg ns "$CNI_NETNS" --arg ip "$ip" '{cniVersion: $v,
      interfaces: [{name: $h, mac: $hm}, {name: $c, mac: $cm, sandbox: $ns}],
      ips: [{address: ($ip + "/32"), gateway: "169.254.1.1", interface: 1}],
      routes: [{dst: "0.0.0.0/0", gw: "169.254.1.1"}], dns: {}}'
  ;;
DEL)
  # DEL must succeed even if ADD never finished, or ran twice (spec: idempotent)
  host="cni${CNI_CONTAINERID:0:11}"
  ip=$(cat "$state/$CNI_CONTAINERID" 2>/dev/null)
  [ -n "$ip" ] && ip route del "$ip/32" 2>/dev/null
  ip link del "$host" 2>/dev/null
  rm -f "$state/$CNI_CONTAINERID"
  log "released ${ip:-nothing}"
  ;;
CHECK)
  host="cni${CNI_CONTAINERID:0:11}"
  [ -e "/sys/class/net/$host" ] || fail 102 "host veth $host is missing"
  ;;
STATUS)
  # ready while an address is free (spec: STATUS fails with 50 when no ADD can succeed)
  used=$(ls "$state" | wc -l); used=$((used))
  [ "$used" -lt 241 ] || fail 50 "all 241 addresses are in use"
  log "ready, $used of 241 addresses in use"; exit 0 ;;
GC)
  # remove the state of every attachment the runtime no longer lists in cni.dev/valid-attachments
  keep=$(jq -r '."cni.dev/valid-attachments"[]?.containerID' <<<"$conf")
  for f in "$state"/*; do
    [ -e "$f" ] || continue; id=$(basename "$f")
    grep -qx "$id" <<<"$keep" || { CNI_CONTAINERID=$id; ip route del "$(cat "$f")/32" 2>/dev/null
      ip link del "cni${id:0:11}" 2>/dev/null; rm -f "$f"; log "gc"; }
  done ;;
*)
  fail 4 "unknown CNI_COMMAND ${CNI_COMMAND:-}" ;;
esac
PLUGIN
chmod 755 /opt/cni/bin/pyite-cni
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"}
  ]
}
JSON
# `labctl start --solved` runs this right after deploy: wait for the API, then for the node to go Ready
for _ in $(seq 1 60); do kubectl get node n1 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/n1 --timeout=120s >/dev/null
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: hello, labels: {app: hello}}
spec:
  containers:
    - name: hello
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo hello > /www/index.html && exec httpd -f -p 80 -h /www"]
YAML
kubectl wait --for=condition=Ready pod/hello --timeout=90s >/dev/null
