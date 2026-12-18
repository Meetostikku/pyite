#!/bin/bash
# pbx: Asterisk at head office with one branch phone (1001 alice) and an echo test (600).
# Nothing is marked yet: Asterisk sends SIP and RTP with DSCP 0 unless told otherwise.
ip addr add 10.0.10.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.10.1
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

; the transport carries SIP signalling
[udp]
type=transport
protocol=udp
bind=0.0.0.0:5060

; what every phone shares: G.711 u-law only, the media through the PBX
[phone](!)
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
rtp_symmetric=yes

[1001](phone)
auth=1001-auth
aors=1001
callerid="Alice" <1001>
[1001-auth]
type=auth
auth_type=userpass
username=1001
password=alice-secret
[1001]
type=aor
max_contacts=1
remove_existing=yes
qualify_frequency=0
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[office]
exten => 1001,1,Dial(PJSIP/1001,20)
 same => n,Hangup()
; 600: echo test, everything you send comes straight back
exten => 600,1,Answer()
 same => n,Echo()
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
