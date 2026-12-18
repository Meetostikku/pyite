# Task 3: the shell alternative on r2: a loop writes a .prom file for node_exporter's textfile collector
cat > /usr/local/bin/ospf-textfile.sh <<'SH'
#!/bin/sh
# Every 15 s, count r2's Full OSPF neighbors and write the number where node_exporter reads it.
dir=/var/lib/node_exporter/textfile
while true; do
  n=$(vtysh -c 'show ip ospf neighbor json' | jq '[.neighbors[][] | select(.converged == "Full")] | length')
  printf '# HELP frr_ospf_neighbors_full OSPF neighbors in state Full.\n# TYPE frr_ospf_neighbors_full gauge\nfrr_ospf_neighbors_full %s\n' "$n" >"$dir/frr_ospf.prom.tmp"
  mv "$dir/frr_ospf.prom.tmp" "$dir/frr_ospf.prom"
  sleep 15
done
SH
chmod +x /usr/local/bin/ospf-textfile.sh
pkill -f "sh /usr/local/bin/ospf-textfile"
nohup /usr/local/bin/ospf-textfile.sh >/dev/null 2>&1 &
sleep 8
