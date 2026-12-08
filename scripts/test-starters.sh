#!/bin/bash
# deploy-test each builder starter on a mixed srl/frr/host lab, through the builder API
set -u
cd /pyite || exit 1
for st in ${STARTERS:-addressed isis ebgp}; do
  id=zz-builder-$st
  body=$(cat <<J
{"starter":"$st","regenerate":true,"data":{"id":"$id","title":"builder test $st","topology":{"nodes":{
 "s1":{"kind":"srl","pos":[100,100]},"f1":{"kind":"frr","pos":[300,100]},"f2":{"kind":"frr","pos":[200,250]},
 "h1":{"kind":"host","pos":[0,0]},"h2":{"kind":"host","pos":[300,350]}},
 "links":["s1:e1-1 -- f1:eth1","f1:eth2 -- f2:eth1","f2:eth2 -- s1:e1-2","s1:e1-3 -- h1:eth1","f2:eth3 -- h2:eth1"]}}}
J
)
  echo "== $st: save"; curl -s -XPOST localhost:8080/api/builder/save -H "Content-Type: application/json" -d "$body"; echo
  echo "== $st: start"
  # shellcheck disable=SC2024  # the log is written as you, on purpose: only labctl needs root
  sudo labctl start "$id" >"/tmp/st-$st.log" 2>&1 || { tail -20 "/tmp/st-$st.log"; continue; }
  echo "== $st: check"; sudo labctl check "$id" --wait 150 2>&1 | tail -25
  curl -s "localhost:8080/api/labs/$id/ipam" | python3 -c 'import json,sys; [print(" ",e["prefix"],e["source"],e["description"],[h["node"]+":"+h["iface"]+("" if h.get("live") else "(!)") for h in e["hosts"]]) for e in json.load(sys.stdin)]'
done
# clean up unless KEEP=1
if [ -z "${KEEP:-}" ]; then
  for st in ${STARTERS:-addressed isis ebgp}; do
    sudo labctl stop "zz-builder-$st" >/dev/null 2>&1; rm -rf "/pyite/labs/zz-builder-$st"
  done
fi
