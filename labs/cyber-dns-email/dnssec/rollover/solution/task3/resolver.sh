cat > /usr/local/bin/sig-expiry <<'SCRIPT'
#!/bin/sh
# sig-expiry [SECONDS]: check that each zone's SOA signature, asked of its own server, is valid now and
# for at least SECONDS more (default 300). Exit 1, and say which zone, if not.
min=${1:-300}; now=$(date -u +%s); rc=0
for z in .@10.0.0.2 lab.@10.0.0.3 pyite.lab.@10.0.0.4; do
  name=${z%@*}; srv=${z#*@}
  sig=$(dig +dnssec +norec +noall +answer SOA "$name" @"$srv" | awk '$4 == "RRSIG" && $5 == "SOA" {print $9, $10; exit}')
  if [ -z "$sig" ]; then echo "ALERT $name: no signature from $srv"; rc=1; continue; fi
  set -- $sig
  exp=$(date -u -D %Y%m%d%H%M%S -d "$1" +%s); inc=$(date -u -D %Y%m%d%H%M%S -d "$2" +%s)
  left=$((exp - now))
  if [ $inc -gt $now ] || [ $left -lt $min ]; then
    echo "ALERT $name: signature valid $2 to $1, $left s left"; rc=1
  else
    echo "ok    $name: signature valid to $1, $left s left"
  fi
done
exit $rc
SCRIPT
chmod +x /usr/local/bin/sig-expiry
sig-expiry 300 || true
