# The DS record for shop.pyite.lab, made again from the key-signing key the shop's zone publishes now.
# dnssec-dsfromkey -f - reads DNSKEY records and prints a DS (SHA-256, -2) for each KSK among them.
ds=$(dig +norec +noall +answer DNSKEY shop.pyite.lab @10.0.0.80 | dnssec-dsfromkey -2 -f - shop.pyite.lab)
[ -n "$ds" ] || { echo "no KSK from web for shop.pyite.lab"; exit 1; }
{
  echo "zone pyite.lab"
  echo "update delete shop.pyite.lab. DS"
  echo "$ds" | awk '{print "update add", $1, 60, $2, $3, $4, $5, $6, $7}'
  echo "send"
} | nsupdate -l
dig +norec +short DS shop.pyite.lab @127.0.0.1
