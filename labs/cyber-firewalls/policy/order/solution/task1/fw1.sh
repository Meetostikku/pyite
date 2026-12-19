# CHG-1042 done right: the live rule at the top of forward goes, and one rule in the staff to servers
# chain, in the file, allows exactly what the ticket asks for
f=/root/policy/fw1.nft
grep -q 'CHG-1042' $f || \
  sed -i '/^  chain staff_to_servers {$/a\    ip daddr @app_servers tcp dport 8443 accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan"' $f
nft -c -f $f && nft -f $f
