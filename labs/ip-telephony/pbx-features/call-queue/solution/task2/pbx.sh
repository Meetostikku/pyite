# the support queue: bob and carol are its agents, a waiting caller hears the default class
cat > /etc/asterisk/queues.conf <<'CONF'
[general]

[support]
strategy=ringall
musicclass=default
timeout=8
retry=2
ringinuse=no
member => PJSIP/1002,0,Bob
member => PJSIP/1003,0,Carol
CONF
grep -q '^exten => 3000,' /etc/asterisk/extensions.conf || cat >> /etc/asterisk/extensions.conf <<'CONF'

; 3000: the support queue; a caller waits there for up to 60 s
exten => 3000,1,Answer()
 same => n,Queue(support,,,,60)
 same => n,Hangup()
CONF
asterisk -rx "module reload app_queue.so" >/dev/null
asterisk -rx "dialplan reload" >/dev/null
