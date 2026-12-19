sed -i '/^lab\..*DS/d' /etc/nsd/root.zone
dig +noall +answer lab DNSKEY @10.0.0.3 | dnssec-dsfromkey -2 -f - lab | awk '{print "lab.                  ", $2, $3, $4, $5, $6, $7}' >> /etc/nsd/root.zone
root-sign
