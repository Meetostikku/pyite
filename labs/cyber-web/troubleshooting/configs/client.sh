# client: a customer's computer on the internet. Its trust store holds the lab's root CA only, as a browser
# holds the public roots it ships with; curl and openssl s_client here stand in for the browser. Three tools of
# ours test the shop through waf. They carry the CA's full bundle (root and intermediate), like the web team's
# monitor, so they test the WAF and the shop, not the certificate:
#   shop-visit             one customer's visit: home page, a product, log in, the account page, checkout
#   shop-search            the 20 searches customers type most, each once; prints those the WAF blocked
#   waf-probe PATH FIELD   CRS's own test value (/etc/passwd) in one field: a WAF that works answers 403
#   eth1 203.0.113.10/24, the internet LAN
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 203.0.113.10/24 dev eth1
grep -q 'shop.pyite.lab' /etc/hosts || printf '203.0.113.80 shop.pyite.lab\n203.0.113.5 ca.pyite.lab\n' >> /etc/hosts
install -d -m 755 /etc/pyite

cat > /usr/local/bin/shop-visit <<'SH'
#!/bin/sh
# shop-visit (ours): one customer's visit to https://shop.pyite.lab, through waf. One line per request:
# the final HTTP status, how many redirects curl followed (at most 5, as a browser gives up after a few), the page.
B=/etc/pyite/tools-ca-bundle.pem; U=https://shop.pyite.lab; J=$(mktemp)
r() { m=$1; p=$2; shift 2; if [ $# -gt 0 ]; then
  out=$(curl -s -m 5 -L --max-redirs 5 --cacert $B -b "$J" -c "$J" -o /dev/null -w '%{http_code} %{num_redirects}' --data "$1" "$U$p" 2>/dev/null)
else
  out=$(curl -s -m 5 -L --max-redirs 5 --cacert $B -b "$J" -c "$J" -o /dev/null -w '%{http_code} %{num_redirects}' "$U$p" 2>/dev/null)
fi; echo "${out%% *} after ${out##* } redirects  $m $p"; }
r GET /
r GET /products/7
r GET '/search?q=desk+lamp'
r GET /login
r POST /login 'user=alice&pass=wonderland'
r GET /account
r GET /checkout
r POST /checkout/delivery "name=Mary+O%27Neil&address=Apt.+%235%2C+1+High+St&note=Ring+the+bell+twice"
r GET /account/orders
rm -f "$J"
SH
chmod 755 /usr/local/bin/shop-visit

cat > /usr/local/bin/shop-search <<'PY'
#!/usr/bin/env python3
"""shop-search (ours): the 20 searches customers type most, each sent once to https://shop.pyite.lab/search."""
import ssl, urllib.error, urllib.parse, urllib.request

SEARCH = ["desk lamp", "reading lamp", "lamp shade 30cm", "bulb e27", "LED strip 5m", "warm white", "black & white lamp",
          "kids' night light", "plug-in timer", "garden lights", "O'Brien floor lamp", "replacement cable 2m",
          "dimmer switch", "lamp -- spare parts", "brass 1920s style", "lamp for 2 or 3 people's desks",
          "union jack lampshade", "select a gift", "100% wool shade", "bulb 60W equivalent"]
ctx = ssl.create_default_context(cafile="/etc/pyite/tools-ca-bundle.pem")
blocked = 0
for s in SEARCH:
    url = "https://shop.pyite.lab/search?q=" + urllib.parse.quote_plus(s)
    try:
        code = urllib.request.urlopen(url, context=ctx, timeout=5).status
    except urllib.error.HTTPError as e:
        code = e.code
    except Exception:
        code = 0
    if code != 200:
        blocked += code == 403
        print(f"{code} {s}")
print(f"{len(SEARCH)} searches: {len(SEARCH) - blocked} passed, {blocked} blocked (403)")
PY
chmod 755 /usr/local/bin/shop-search

cat > /usr/local/bin/waf-probe <<'SH'
#!/bin/sh
# waf-probe PATH FIELD (ours): CRS's installation test value, /etc/passwd, in one field of one page.
# GET for /search, a form POST otherwise. A working WAF answers 403. It is a test value, not an attack.
p=${1:?usage: waf-probe PATH FIELD}; f=${2:?usage: waf-probe PATH FIELD}
if [ "$p" = /search ]; then
  code=$(curl -s -m 5 --cacert /etc/pyite/tools-ca-bundle.pem -o /dev/null -w '%{http_code}' "https://shop.pyite.lab$p?$f=/etc/passwd")
else
  code=$(curl -s -m 5 --cacert /etc/pyite/tools-ca-bundle.pem -o /dev/null -w '%{http_code}' --data "$f=/etc/passwd" "https://shop.pyite.lab$p")
fi
echo "$code $p $f=/etc/passwd"
SH
chmod 755 /usr/local/bin/waf-probe

# lab plumbing, at start-up only: trust the lab root CA, as a browser trusts a public one it ships with;
# the tools' bundle adds the intermediate
install -d -m 700 /run/pyite
cat > /run/pyite/job.sh <<'JOB'
rm -f "$0"
for i in $(seq 120); do
  curl -sf -m 3 http://ca.pyite.lab/root.crt -o /etc/pyite/root.crt && curl -sf -m 3 http://ca.pyite.lab/intermediate.crt -o /etc/pyite/intermediate.crt && break; sleep 1
done
cat /etc/pyite/intermediate.crt /etc/pyite/root.crt > /etc/pyite/tools-ca-bundle.pem
cp /etc/pyite/root.crt /usr/local/share/ca-certificates/pyite-lab-root.crt; update-ca-certificates >/dev/null 2>&1
JOB
setsid bash /run/pyite/job.sh </dev/null >/dev/null 2>&1 &
