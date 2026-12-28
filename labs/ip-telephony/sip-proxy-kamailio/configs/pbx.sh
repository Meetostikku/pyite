#!/bin/bash
# pbx: Asterisk behind the SIP proxy: it trusts calls from 10.0.20.20 and answers 600 (echo test) and 700 (greeting).
ip addr add 10.0.10.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.10.1
mkdir -p /etc/asterisk/pyite
cat > /etc/asterisk/asterisk.conf <<'CONF'
[options]
verbose=3
CONF
cat > /etc/asterisk/logger.conf <<'CONF'
[logfiles]
messages => notice,warning,error,verbose
CONF
cat > /etc/asterisk/pjsip.conf <<'CONF'
[global]
type=global
user_agent=PYITE-PBX

[udp]
type=transport
protocol=udp
bind=0.0.0.0:5060

; the SIP proxy: calls from its address need no password
[proxy]
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
[proxy]
type=identify
endpoint=proxy
match=10.0.20.20
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[office]
; 600: echo test, everything you send comes straight back
exten => 600,1,Answer()
 same => n,Echo()
; 700: a recorded greeting, then hang up
exten => 700,1,Answer()
 same => n,Playback(hello-world)
 same => n,Hangup()
CONF
cat > /etc/asterisk/rtp.conf <<'CONF'
[general]
rtpstart=10000
rtpend=10099
CONF
cat > /etc/asterisk/modules.conf <<'CONF'
[modules]
autoload=yes
noload => chan_iax2.so
noload => res_pjsip_phoneprov.so
CONF
asterisk -f -U asterisk -G asterisk >/var/log/asterisk-console.log 2>&1 &
