cat > /etc/bind/policy.conf <<'CONF'
dnssec-policy "lab" {
  keys { csk lifetime unlimited algorithm ecdsap256sha256; };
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
zone "pyite.lab" {
  type primary;
  file "/var/bind/pyite.lab.zone";
  dnssec-policy "lab";
  inline-signing yes;
  key-directory "/var/bind/keys";
  parental-agents { 10.0.0.3; };   // where BIND checks that the DS for this key is published
};
CONF
rndc reconfig
