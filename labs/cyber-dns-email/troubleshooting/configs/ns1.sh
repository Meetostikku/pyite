# ns1: the DNS team's authoritative server (BIND 9.18). It answers for pyite.lab, signed with BIND's
# default dnssec-policy (one CSK, algorithm 13), for partner.lab and for the mail vendors' domains
# (not signed). It delegates shop.pyite.lab to the web team's server, web. Records are changed with
# dynamic updates, and BIND signs each change at once:
#   on ns1 itself (nsupdate -l): any record, in any zone;
#   mta1, with the TSIG key mta1-dkim: only TXT records under _domainkey.pyite.lab (its DKIM keys).
# The secret is a lab test value, the same in mta1's start script.
ip link set eth1 mtu 1500
ip addr add 10.0.0.4/24 dev eth1
printf 'nameserver 10.0.0.53\n' > /etc/resolv.conf
mkdir -p /var/bind/zones /var/bind/keys /run/named
# the shop's delegation: its name server, and the DS record for the shop's key-signing key, as the
# web team handed it over (dnssec-dsfromkey prints a DS from a key's public half)
mkdir -p /tmp/shop-ds && cd /tmp/shop-ds
dnssec-keygen -q -a ECDSAP256SHA256 -f KSK -L 60 shop.pyite.lab >/dev/null
shop_ds=$(dnssec-dsfromkey -2 Kshop.pyite.lab.*.key)
cd / && rm -rf /tmp/shop-ds
# the DKIM key pyite.lab published for its mail (selector s2026)
openssl genrsa -out /tmp/s2026.key 2048 2>/dev/null
p=$(openssl rsa -in /tmp/s2026.key -pubout -outform DER 2>/dev/null | base64 -w0); rm -f /tmp/s2026.key
cat > /var/bind/zones/pyite.lab <<ZONE
\$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.pyite.lab. 1 3600 600 86400 10
@         NS   ns1
@         MX   10 mta1
ns1       A    10.0.0.4
resolver  A    10.0.0.53
mta1      A    10.0.0.25
client    A    10.0.0.10
; the shop is the web team's zone, on their own server
shop      NS   ns.shop
ns.shop   A    10.0.0.80
$shop_ds
; mail: the servers and vendors that send as pyite.lab, the DKIM key, the DMARC policy
@         TXT  "v=spf1 ip4:10.0.0.24 include:_spf.mailcloud.lab include:spf.helpdesk.lab -all"
s2026._domainkey TXT "v=DKIM1; k=rsa; p=$(echo "$p" | cut -c1-200)" "$(echo "$p" | cut -c201-)"
_dmarc    TXT  "v=DMARC1; p=reject; rua=mailto:dmarc-reports@pyite.lab"
; the newsletter: its own name, server and mail domain
news      A    10.0.0.26
news      MX   10 news
ZONE
cat > /var/bind/zones/partner.lab <<'ZONE'
$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.partner.lab. 1 3600 600 86400 10
@         NS   ns1.pyite.lab.
@         MX   10 mx2
mx2       A    10.0.0.30
@         TXT  "v=spf1 mx -all"
_dmarc    TXT  "v=DMARC1; p=reject"
ZONE
# the vendors that send mail as pyite.lab (their own SPF records, which pyite.lab includes)
cat > /var/bind/zones/mailcloud.lab <<'ZONE'
$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.mailcloud.lab. 1 3600 600 86400 10
@         NS   ns1.pyite.lab.
_spf      TXT  "v=spf1 include:_spf1.mailcloud.lab include:_spf2.mailcloud.lab include:_spf3.mailcloud.lab -all"
_spf1     TXT  "v=spf1 ip4:203.0.113.0/27 -all"
_spf2     TXT  "v=spf1 ip4:203.0.113.32/27 -all"
_spf3     TXT  "v=spf1 ip4:203.0.113.64/27 -all"
ZONE
cat > /var/bind/zones/helpdesk.lab <<'ZONE'
$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.helpdesk.lab. 1 3600 600 86400 10
@         NS   ns1.pyite.lab.
spf       TXT  "v=spf1 a:smtp1.helpdesk.lab a:smtp2.helpdesk.lab -all"
smtp1     A    198.51.100.21
smtp2     A    198.51.100.22
ZONE
cat > /etc/bind/named.conf <<'CONF'
options {
  directory "/var/cache/bind";
  listen-on { 10.0.0.4; 127.0.0.1; };
  listen-on-v6 { ::1; };
  recursion no;
  dnssec-validation no;   // an authoritative server only: it never looks anything up itself
  pid-file "/run/named/named.pid";
  session-keyfile "/run/named/session.key";
  notify no;
};
key "mta1-dkim" { algorithm hmac-sha256; secret "Xt7az5lOH5Dpk7u9GrGix54bzGZEU4s9epGdsiFYQQQ="; };
logging { channel f { file "/var/log/named.log"; severity info; print-time yes; }; category default { f; }; };
controls { inet 127.0.0.1 allow { 127.0.0.1; } keys { "rndc-key"; }; };
include "/etc/bind/rndc.key";
zone "pyite.lab" {
  type primary; file "/var/bind/zones/pyite.lab"; dnssec-policy default; key-directory "/var/bind/keys";
  update-policy { grant local-ddns zonesub any; grant mta1-dkim subdomain _domainkey.pyite.lab. TXT; };
};
zone "partner.lab"   { type primary; file "/var/bind/zones/partner.lab";   update-policy local; };
zone "mailcloud.lab" { type primary; file "/var/bind/zones/mailcloud.lab"; update-policy local; };
zone "helpdesk.lab"  { type primary; file "/var/bind/zones/helpdesk.lab";  update-policy local; };
CONF
rndc-confgen -a -c /etc/bind/rndc.key >/dev/null 2>&1
mkdir -p /var/cache/bind
chown -R named:named /var/bind /var/cache/bind /run/named /etc/bind/rndc.key
touch /var/log/named.log; chown named:named /var/log/named.log
named -c /etc/bind/named.conf -u named
