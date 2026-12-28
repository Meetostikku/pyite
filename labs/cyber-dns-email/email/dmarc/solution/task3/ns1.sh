# pyite.lab asks receivers to reject mail that fails DMARC; reports keep coming.
nsupdate -l <<'NS'
zone pyite.lab
update delete _dmarc.pyite.lab. TXT
update add _dmarc.pyite.lab. 30 TXT "v=DMARC1; p=reject; rua=mailto:dmarc-reports@pyite.lab"
send
NS
