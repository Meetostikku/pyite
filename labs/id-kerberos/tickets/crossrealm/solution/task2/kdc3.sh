# the cross-realm key: the same principal and password in both realms (MIT, Database administration, cross-realm)
kadmin.local -q "addprinc -requires_preauth -pw Harbor+Partner-Trust-2026-q7Lw krbtgt/PARTNER.TEST@HARBOR.TEST" >/dev/null 2>&1
true
