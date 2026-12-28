# pyite.lab's SPF record names mta1 by its DNS name, so a new address follows the A record. The
# vendors that still send stay in by their own records.
nsupdate -l <<'NS'
zone pyite.lab
update delete pyite.lab. TXT
update add pyite.lab. 30 TXT "v=spf1 a:mta1.pyite.lab include:_spf.mailcloud.lab include:spf.helpdesk.lab -all"
send
NS
