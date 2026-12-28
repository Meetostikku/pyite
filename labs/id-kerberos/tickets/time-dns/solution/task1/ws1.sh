grep -q '^ *kdc_timesync' /etc/krb5.conf || sed -i 's/^\[libdefaults\]$/[libdefaults]\n    kdc_timesync = 0/' /etc/krb5.conf
echo Alice-2026 | faketime -f +10m kinit -c FILE:/tmp/skew-cc alice >/dev/null 2>&1; rm -f /tmp/skew-cc
true
