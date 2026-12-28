#!/bin/bash
# pbx-a: Asterisk for office A: phone 1001 (alice), and a SIP trunk to office B at 10.0.20.10.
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
user_agent=PYITE-PBX-A

[udp]
type=transport
protocol=udp
bind=0.0.0.0:5060

; the office's phone: G.711 u-law only, the media through the PBX (direct_media=no)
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

; the trunk to office B: calls from 10.0.20.10 are the other PBX's; calls to it go to that address
[office-b]
type=endpoint
context=from-trunk
disallow=all
allow=ulaw
direct_media=no
aors=office-b
[office-b]
type=aor
contact=sip:10.0.20.10:5060
[office-b]
type=identify
endpoint=office-b
match=10.0.20.10
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
; calls from this office's phone
[office]
; 1XXX: a phone in this office
exten => _1XXX,1,Dial(PJSIP/${EXTEN},20)
 same => n,Hangup()
; 2XXX: a phone in office B, over the trunk
exten => _2XXX,1,Dial(PJSIP/${EXTEN}@office-b,30)
 same => n,Hangup()

; calls arriving over the trunk: only numbers in this office
[from-trunk]
exten => _1XXX,1,Dial(PJSIP/${EXTEN},20)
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
