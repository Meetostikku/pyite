cat > /etc/bind/policy.conf <<'CONF'
dnssec-policy "tld" {
  keys {
    ksk lifetime unlimited algorithm ecdsap256sha256;
    zsk lifetime unlimited algorithm ecdsap256sha256;
  };
  nsec3param iterations 0 optout no salt-length 0;
  dnskey-ttl 60;
  max-zone-ttl 60;
  zone-propagation-delay 5;
  publish-safety 10;
  retire-safety 10;
  parent-ds-ttl 60;
  parent-propagation-delay 10;
  signatures-validity 10m;
  signatures-validity-dnskey 10m;
  signatures-refresh 8m;
  signatures-jitter 1m;
};
CONF
cat > /etc/bind/zones.conf <<'CONF'
zone "lab" {
  type primary;
  file "/var/bind/lab.zone";
  dnssec-policy "tld";
  inline-signing yes;
  key-directory "/var/bind/keys";
};
CONF
ds=$(dig +noall +answer pyite.lab DNSKEY @10.0.0.4 | dnssec-dsfromkey -2 -f - pyite.lab)
cat > /var/bind/lab.zone <<ZONE
\$TTL 60
@               SOA  ns.tld.lab. admin.tld.lab. 2 3600 600 86400 60
@               NS   ns.tld.lab.
ns.tld          A    10.0.0.3
a.root          A    10.0.0.2
; delegation: pyite.lab. is answered by ns1.pyite.lab., and this is the digest of its key
pyite           NS   ns1.pyite.lab.
ns1.pyite       A    10.0.0.4
$ds
ZONE
rndc reconfig
rndc reload lab
