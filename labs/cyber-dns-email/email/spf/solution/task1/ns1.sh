# Publish pyite.lab's SPF policy: only mta1 (192.168.3.10) sends mail for pyite.lab; everything else fails.
nsupdate -l <<'NS'
zone pyite.lab
update delete pyite.lab. TXT
update add pyite.lab. 30 TXT "v=spf1 ip4:192.168.3.10 -all"
send
NS
