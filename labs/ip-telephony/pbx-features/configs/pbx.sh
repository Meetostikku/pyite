#!/bin/bash
# pbx: Asterisk with three phones (1001 alice, 1002 bob, 1003 carol) and an echo test (600).
# No voicemail, ring groups, queues or call records yet: the labs of this series add them.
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

[1002](phone)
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

[1003](phone)
auth=1003-auth
aors=1003
callerid="Carol" <1003>
[1003-auth]
type=auth
auth_type=userpass
username=1003
password=carol-secret
[1003]
type=aor
max_contacts=1
remove_existing=yes
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[office]
; 1001 to 1003 ring the phone registered for that number for up to 10 s; then the call ends
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},10)
 same => n,NoOp(DIALSTATUS=${DIALSTATUS})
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
# no mailboxes, no queues and no music-on-hold class yet
cat > /etc/asterisk/voicemail.conf <<'CONF'
[general]
format=wav
CONF
# (app_voicemail and app_queue decline to load when their file is missing or empty: each gets a [general])
cat > /etc/asterisk/queues.conf <<'CONF'
[general]
CONF
: > /etc/asterisk/musiconhold.conf
# call detail records (CDRs) off: no record of any call yet (the cdr step turns them on)
cat > /etc/asterisk/cdr.conf <<'CONF'
[general]
enable=no
CONF
cat > /etc/asterisk/modules.conf <<'CONF'
[modules]
autoload=yes
noload => chan_iax2.so
noload => res_pjsip_phoneprov.so
; one CDR backend only, cdr_custom (the cdr step): the fixed-format CSV backend stays off
noload => cdr_csv.so
CONF
asterisk -f -U asterisk -G asterisk >/var/log/asterisk-console.log 2>&1 &
