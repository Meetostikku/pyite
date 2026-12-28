# TLS without decrypting: drop any handshake that names admin.example.net (the name is in the clear, in
# the ClientHello's SNI), and alert on the attacker's Python TLS client by its JA4 fingerprint.
R=/etc/suricata/rules/fw1.rules
grep -q 'sid:1000103;' $R || echo 'drop tls any any -> 192.168.20.10 443 (msg:"FW1 TLS to the admin portal name"; tls.sni; content:"admin.example.net"; nocase; sid:1000103; rev:1;)' >> $R
grep -q 'sid:1000104;' $R || echo 'alert tls any any -> any any (msg:"FW1 Python ssl client (JA4)"; ja4.hash; content:"t13d181100_85036bcba153_7452fd1b1717"; sid:1000104; rev:1;)' >> $R
kill -USR2 $(cat /var/run/suricata.pid)
sleep 3
