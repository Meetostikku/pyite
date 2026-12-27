#!/bin/bash
# pbx-b: Asterisk for office B: phone 2001 (bob), and a SIP trunk to office A at 10.0.10.10.
ip addr add 10.0.20.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.20.1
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
user_agent=PYITE-PBX-B

[udp]
type=transport
protocol=udp
bind=0.0.0.0:5060

; the office's phone: G.711 u-law only, the media through the PBX (direct_media=no)
[2001]
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
rtp_symmetric=yes
auth=2001-auth
aors=2001
callerid="Bob" <2001>
[2001-auth]
type=auth
auth_type=userpass
username=2001
password=bob-2026-q4
[2001]
type=aor
max_contacts=1
remove_existing=yes

; the trunk to office A: calls from 10.0.10.10 are the other PBX's; calls to it go to that address
; rebuilt Thursday from the head office trunk template
[office-a]
type=endpoint
context=from-trunk
disallow=all
allow=alaw
direct_media=no
aors=office-a
[office-a]
type=aor
contact=sip:10.0.10.10:5060
[office-a]
type=identify
endpoint=office-a
match=10.0.10.10
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
; calls from this office's phone
[office]
; 1XXX: a phone in office A, over the trunk
exten => _1XXX,1,Dial(PJSIP/${EXTEN}@office-a,30)
 same => n,Hangup()
; 2XXX: a phone in this office
exten => _2XXX,1,Dial(PJSIP/${EXTEN},20)
 same => n,Hangup()

; calls arriving over the trunk: only numbers in this office
[from-trunk]
exten => _2XXX,1,Dial(PJSIP/${EXTEN},20)
 same => n,Hangup()
CONF
cat > /etc/asterisk/rtp.conf <<'CONF'
[general]
rtpstart=20000
rtpend=20099
CONF
cat > /etc/asterisk/modules.conf <<'CONF'
[modules]
autoload=yes
noload => chan_iax2.so
noload => res_pjsip_phoneprov.so
CONF
asterisk -f -U asterisk -G asterisk >/var/log/asterisk-console.log 2>&1 &
