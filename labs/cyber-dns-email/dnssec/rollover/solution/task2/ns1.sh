# roll the combined key of pyite.lab once, but only once BIND has seen its DS at the parent
n=$(ls /var/bind/keys/Kpyite.lab.+013+*.key | wc -l)
if [ "$n" -lt 2 ]; then
  i=0; while [ $i -lt 45 ] && rndc dnssec -status pyite.lab | grep -q 'ds: *hidden'; do sleep 2; i=$((i+1)); done
  old=$(dig +norec +short pyite.lab CDS @127.0.0.1)
  csk=$(rndc dnssec -status pyite.lab | awk '/^key:/ && /CSK/ {print $2; exit}')
  rndc dnssec -rollover -key "$csk" pyite.lab
  # wait until the new key's CDS replaces the old one (dnskey-ttl, publish-safety and propagation: about a minute)
  i=0; while [ $i -lt 45 ]; do
    now=$(dig +norec +short pyite.lab CDS @127.0.0.1)
    [ -n "$now" ] && [ "$now" != "$old" ] && break
    sleep 2; i=$((i+1))
  done
fi
dig +norec +short pyite.lab CDS @127.0.0.1
