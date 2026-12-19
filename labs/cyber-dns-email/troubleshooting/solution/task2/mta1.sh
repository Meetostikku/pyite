# Publish the public half of the key mta1 signs with, at the selector its signatures name, with mta1's
# own TSIG key (ns1 lets that key change TXT records under _domainkey.pyite.lab and nothing else).
sel=$(awk -F'"' '/selector/ {print $2}' /etc/rspamd/local.d/dkim_signing.conf)
key=$(awk -F'"' '/path/ {print $2}' /etc/rspamd/local.d/dkim_signing.conf)
p=$(openssl rsa -in "$key" -pubout -outform DER 2>/dev/null | base64 -w0)
[ -n "$p" ] || { echo "cannot read $key"; exit 1; }
nsupdate -k /root/dkim-update.key <<NS
server 10.0.0.4
zone pyite.lab
update delete $sel._domainkey.pyite.lab. TXT
update add $sel._domainkey.pyite.lab. 30 TXT "v=DKIM1; k=rsa; p=$(echo "$p" | cut -c1-200)" "$(echo "$p" | cut -c201-)"
send
NS
dig +short TXT "$sel._domainkey.pyite.lab" | cut -c1-60
