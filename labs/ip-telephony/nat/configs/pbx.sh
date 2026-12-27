#!/bin/bash
# pbx: Asterisk at the head office with two phones, 1001 alice (at home, behind nat1) and 1002 bob.
# Set up for phones on the company's own routed network: nothing here expects a NAT yet.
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

; what every phone shares: G.711 u-law only, the media through the PBX,
; and no NAT help: trust the addresses the phone writes in its messages
[phone](!)
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
force_rport=no
rewrite_contact=no
rtp_symmetric=no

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
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[office]
; 1001 and 1002 ring the phone registered for that number for up to 15 s
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},15)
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
; when an endpoint turns ICE on (voip-nat-ice-turn), offer only the lab address as a host candidate:
; eth0 is the lab's management network, which is not part of the story
ice_deny=0.0.0.0/0
ice_deny=::/0
ice_permit=10.0.10.10/32
CONF
: > /etc/asterisk/musiconhold.conf
cat > /etc/asterisk/modules.conf <<'CONF'
[modules]
autoload=yes
noload => chan_iax2.so
noload => res_pjsip_phoneprov.so
CONF
asterisk -f -U asterisk -G asterisk >/var/log/asterisk-console.log 2>&1 &
