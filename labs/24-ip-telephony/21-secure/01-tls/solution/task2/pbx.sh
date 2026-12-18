# a TLS transport on port 5061 with the PBX's certificate and key, next to the UDP one
grep -q '^\[tls\]' /etc/asterisk/pjsip.conf || cat >> /etc/asterisk/pjsip.conf <<'CONF'

[tls]
type=transport
protocol=tls
bind=0.0.0.0:5061
cert_file=/etc/asterisk/keys/pbx.crt
priv_key_file=/etc/asterisk/keys/pbx.key
method=tlsv1_2
CONF
asterisk -rx "module reload res_pjsip.so"
