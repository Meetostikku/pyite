grep -q '^ *dns_canonicalize_hostname' /etc/krb5.conf || sed -i 's/^\[libdefaults\]$/[libdefaults]\n    dns_canonicalize_hostname = false/' /etc/krb5.conf
