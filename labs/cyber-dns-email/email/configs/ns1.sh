# ns1: the lab's authoritative DNS for every domain (BIND 9.18). pyite.lab and partner.lab are signed
# with BIND's default dnssec-policy (one CSK, ECDSA P-256 SHA-256, algorithm 13). Records are changed
# with dynamic updates, and BIND signs each change at once:
#   from ns1 itself (nsupdate -l): any record, in any zone;
#   mta1, with the TSIG key mta1-dkim: only TXT records under _domainkey.pyite.lab (its DKIM keys);
#   mx2, with the TSIG key mx2-tlsa: only the TLSA record of its own SMTP port (DANE).
# The two secrets are lab test values, the same in mta1's and mx2's start scripts.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route add default via 192.168.1.1
printf 'nameserver 192.168.2.10\n' > /etc/resolv.conf
mkdir -p /var/bind/zones /var/bind/keys /var/cache/bind /run/named
cat > /var/bind/zones/pyite.lab <<'ZONE'
$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.pyite.lab. 1 3600 600 86400 10
@         NS   ns1
@         MX   10 mx1
ns1       A    192.168.1.10
resolver  A    192.168.2.10
mta1      A    192.168.3.10
mx1       A    192.168.4.10
clients   A    192.168.5.10
ZONE
cat > /var/bind/zones/partner.lab <<'ZONE'
$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.partner.lab. 1 3600 600 86400 10
@         NS   ns1.pyite.lab.
@         MX   10 mx2
mx2       A    192.168.6.10
fwd1      A    192.168.7.10
lists     MX   10 fwd1
lists     TXT  "v=spf1 ip4:192.168.7.10 -all"
ZONE
cat > /var/bind/zones/pyite-lab.example <<'ZONE'
$TTL 30
@         SOA  ns1.pyite.lab. hostmaster.pyite-lab.example. 1 3600 600 86400 10
@         NS   ns1.pyite.lab.
@         MX   10 mail
mail      A    198.51.100.10
@         TXT  "v=spf1 ip4:198.51.100.10 -all"
ZONE
cat > /etc/bind/named.conf <<'CONF'
options {
  directory "/var/cache/bind";
  listen-on { 192.168.1.10; 127.0.0.1; };
  listen-on-v6 { ::1; };
  recursion no;
  dnssec-validation no;   # an authoritative server only: it never looks anything up itself
  pid-file "/run/named/named.pid";
  session-keyfile "/run/named/session.key";
};
key "mta1-dkim" { algorithm hmac-sha256; secret "Xt7az5lOH5Dpk7u9GrGix54bzGZEU4s9epGdsiFYQQQ="; };
key "mx2-tlsa"  { algorithm hmac-sha256; secret "SiAwpwDZiiuaR2xHaL7wvtc7CtZeNwiNrp0hHorCt9s="; };
logging { channel f { file "/var/log/named.log"; severity info; print-time yes; }; category default { f; }; };
zone "pyite.lab" {
  type primary; file "/var/bind/zones/pyite.lab"; dnssec-policy default; key-directory "/var/bind/keys";
  update-policy { grant local-ddns zonesub any; grant mta1-dkim subdomain _domainkey.pyite.lab. TXT; };
};
zone "partner.lab" {
  type primary; file "/var/bind/zones/partner.lab"; dnssec-policy default; key-directory "/var/bind/keys";
  update-policy { grant local-ddns zonesub any; grant mx2-tlsa name _25._tcp.mx2.partner.lab. TLSA; };
};
zone "pyite-lab.example" { type primary; file "/var/bind/zones/pyite-lab.example"; update-policy local; };
CONF
chown -R named:named /var/bind /var/cache/bind /run/named
touch /var/log/named.log; chown named:named /var/log/named.log
named -c /etc/bind/named.conf -u named
