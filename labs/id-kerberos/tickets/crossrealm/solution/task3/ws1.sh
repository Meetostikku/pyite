# the partner's KDC, its DNS domain, and the direct path from HARBOR.TEST to PARTNER.TEST (krb5.conf(5))
grep -q '^ *PARTNER.TEST = {' /etc/krb5.conf || sed -i '/^\[domain_realm\]/i\    PARTNER.TEST = {\n        kdc = kdc3.partner.test\n    }\n' /etc/krb5.conf
grep -q '^ *\.partner\.test = PARTNER.TEST' /etc/krb5.conf || sed -i '/^\[domain_realm\]/a\    .partner.test = PARTNER.TEST\n    partner.test = PARTNER.TEST' /etc/krb5.conf
grep -q '^\[capaths\]' /etc/krb5.conf || printf '\n[capaths]\n    HARBOR.TEST = {\n        PARTNER.TEST = .\n    }\n' >> /etc/krb5.conf
su - alice -c 'echo Alice-2026 | kinit alice' >/dev/null 2>&1
su - alice -c 'kvno host/kdc3.partner.test@PARTNER.TEST' >/dev/null 2>&1
true
