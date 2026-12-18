#!/bin/bash
# pbx: Asterisk with two phones (1001 alice, 1002 bob), an echo test (600) and a recorded greeting (700).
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

; each phone: G.711 u-law only, the media through the PBX (direct_media=no)
[1001]
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
rtp_symmetric=yes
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

[1002]
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
rtp_symmetric=yes
auth=1002-auth
aors=1002
callerid="Bob" <1002>
[1002-auth]
type=auth
auth_type=userpass
username=1002
password=bob-secret
[1002]
type=aor
max_contacts=1
remove_existing=yes
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[office]
; 1001 and 1002 ring the phone registered for that number for up to 20 s
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},20)
 same => n,Hangup()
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
