# roll the zone-signing key of lab. once (pre-publication, run by BIND's key manager)
n=$(grep -l 'DNSKEY 256 3 13' /var/bind/keys/Klab.+013+*.key 2>/dev/null | wc -l)
if [ "$n" -lt 2 ]; then
  zsk=$(rndc dnssec -status lab | awk '/^key:/ && /ZSK/ {print $2; exit}')
  rndc dnssec -rollover -key "$zsk" lab
fi
sleep 2
rndc dnssec -status lab | grep -E '^key|rollover|zone rrsig'
