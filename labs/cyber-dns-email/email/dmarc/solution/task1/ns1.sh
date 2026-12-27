# DMARC in monitoring mode: no change to delivery, but receivers send aggregate reports to pyite.lab.
nsupdate -l <<'NS'
zone pyite.lab
update delete _dmarc.pyite.lab. TXT
update add _dmarc.pyite.lab. 30 TXT "v=DMARC1; p=none; rua=mailto:dmarc-reports@pyite.lab"
send
NS
