# The zone-pair matrix, from the flow inventory in /etc/flowgrid/flows.txt (rows: where a flow starts)
mkdir -p /root/policy
cat > /root/policy/matrix.md <<'MD'
| from \ to | outside | dmz | staff | guest | servers | mgmt |
|---|---|---|---|---|---|---|
| **outside** | - | web: tcp/80, tcp/443, udp/53 | deny | deny | deny | deny |
| **dmz** | deny | - | deny | deny | app1: tcp/443 | deny |
| **staff** | tcp/443, icmp echo | deny | - | deny | app1: tcp/443 | deny |
| **guest** | tcp/80, tcp/443 | deny | deny | - | deny | deny |
| **servers** | tcp/443 | deny | deny | deny | - | deny |
| **mgmt** | deny | from log1: tcp/22 | deny | deny | from log1: tcp/22 | - |
MD
