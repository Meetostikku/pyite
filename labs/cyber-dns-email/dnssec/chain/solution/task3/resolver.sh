dig +noall +answer . DNSKEY @10.0.0.2 > /etc/unbound/root.dnskey
dnssec-dsfromkey -2 -f /etc/unbound/root.dnskey . > /etc/unbound/root.key
wget -qO- http://10.0.0.2/root-anchors.txt
cat /etc/unbound/root.key
cat > /etc/unbound/local.d/anchor.conf <<'CONF'
  # the lab root's key-signing key, as a DS record, checked against the root operator's page
  trust-anchor-file: /etc/unbound/root.key
CONF
unbound-control -c /etc/unbound/unbound.conf reload
