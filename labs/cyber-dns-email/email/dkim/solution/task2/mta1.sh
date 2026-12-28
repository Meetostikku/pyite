# Publish the public half of the key as s2026._domainkey.pyite.lab, with mta1's own TSIG key
# (ns1 lets that key change TXT records under _domainkey.pyite.lab and nothing else).
p=$(openssl rsa -in /var/lib/rspamd/dkim/pyite.lab.s2026.key -pubout -outform DER 2>/dev/null | base64 -w0)
nsupdate -k /root/dkim-update.key <<NS
server 192.168.1.10
zone pyite.lab
update delete s2026._domainkey.pyite.lab. TXT
update add s2026._domainkey.pyite.lab. 30 TXT "v=DKIM1; k=rsa; p=$(echo "$p" | cut -c1-200)" "$(echo "$p" | cut -c201-)"
send
NS
