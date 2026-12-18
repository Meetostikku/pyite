ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/prometheus /etc/pmacct
# prom QUERY: ask the local Prometheus (once it runs) and print the answer as "labels value" lines
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r '.data.result[]? | "\(.metric | del(.__name__) | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])"'
SH
chmod +x /usr/local/bin/prom
