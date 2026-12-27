mkdir -p /etc/delv
dig +noall +answer . DNSKEY @10.0.0.2 | dnssec-dsfromkey -2 -f - . | awk '{printf "trust-anchors {\n  . static-ds %s %s %s \"%s\";\n};\n", $4, $5, $6, $7}' > /etc/delv/root.anchor
cat /etc/delv/root.anchor
