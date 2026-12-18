#!/bin/bash
# pbx: the office's Asterisk: phones 1001 (alice) and 1002 (bob), and SIP trunks to two carriers,
# carrier-a (198.51.100.10, UK calls) and carrier-b (203.0.113.10, international calls).
ip addr add 10.0.10.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.10.1
mkdir -p /root/answers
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
bind=10.0.10.10:5060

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

; the trunks: calls to a carrier go to its fixed address; calls from that address are the carrier's
[trunk](!)
type=endpoint
context=from-carrier
disallow=all
allow=ulaw
direct_media=no

[carrier-a](trunk)
aors=carrier-a
[carrier-a]
type=aor
contact=sip:198.51.100.10:5060
[carrier-a]
type=identify
endpoint=carrier-a
match=198.51.100.10

[carrier-b](trunk)
aors=carrier-b
[carrier-b]
type=aor
contact=sip:203.0.113.10:5060
[carrier-b]
type=identify
endpoint=carrier-b
match=203.0.113.10
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
; calls from the office's phones
[office]
; 100X: a phone in this office
exten => _100X,1,Dial(PJSIP/${EXTEN},20)
 same => n,Hangup()

; national: 0 and ten more digits (a UK number as people write it), to carrier-a
exten => _0[1-9]XXXXXXXXX,1,Dial(PJSIP/${EXTEN}@carrier-a,30)
 same => n,NoOp(carrier-a: DIALSTATUS=${DIALSTATUS})
 same => n,Hangup()

; international: 00, the country code and the number, to carrier-b
exten => _00X.,1,Dial(PJSIP/${EXTEN}@carrier-b,30)
 same => n,NoOp(carrier-b: DIALSTATUS=${DIALSTATUS})
 same => n,Hangup()

; calls arriving from a carrier: only the office's own numbers (its DIDs), never back out
[from-carrier]
exten => +442079460101,1,Dial(PJSIP/1001,20)
exten => +442079460102,1,Dial(PJSIP/1002,20)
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
