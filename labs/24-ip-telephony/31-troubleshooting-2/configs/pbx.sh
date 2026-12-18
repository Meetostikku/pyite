#!/bin/bash
# pbx: head office's Asterisk. Phones 1001 (alice, at the branch, behind NAT) and 1002 (bob, at head office),
# an echo test (600) and the help-desk menu (500), which asks for a four-digit staff number.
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

; from the head office template: addresses outside local_net are told to reach the PBX at its public address
[udp]
type=transport
protocol=udp
bind=0.0.0.0:5060
local_net=10.0.0.0/8
external_signaling_address=198.51.100.20

[phone](!)
type=endpoint
context=office
disallow=all
allow=ulaw
direct_media=no
dtmf_mode=rfc4733

; alice works from the branch office, behind its router's NAT
[1001](phone)
auth=1001-auth
aors=1001
callerid="Alice" <1001>
force_rport=yes
rewrite_contact=yes
rtp_symmetric=no
dtmf_mode=info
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
rtp_symmetric=yes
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
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},20)
 same => n,Hangup()
; 500: the help-desk menu. It asks for a four-digit staff number and logs what it heard.
exten => 500,1,Answer()
 same => n,Read(STAFF,,4,,,10)
 same => n,NoOp(help desk: DIGITS=${STAFF} READSTATUS=${READSTATUS} from ${CALLERID(num)})
 same => n,Hangup()
; 600: echo test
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
