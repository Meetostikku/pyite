# mta1 looks up MX and TLSA records with DNSSEC, and where a validated TLSA record exists it must use
# TLS and the server's key must match it; otherwise the mail waits in the queue.
postconf -e 'smtp_dns_support_level = dnssec' 'smtp_tls_security_level = dane'
postfix reload
