# A rule that names docs.example by its TLS server name, and Suricata reading the copy on eth1
cat > /etc/suricata/rules/steer.rules <<'RULES'
alert tls $HOME_NET any -> $EXTERNAL_NET 443 (msg:"steer: docs.example by server name"; tls.sni; content:"docs.example"; startswith; endswith; nocase; metadata:steer sni_v4; sid:1000101; rev:1;)
RULES
pgrep -x Suricata-Main >/dev/null || \
  suricata -c /etc/suricata/suricata.yaml -S /etc/suricata/rules/steer.rules --af-packet=eth1 -k none -D >/dev/null 2>&1
true
