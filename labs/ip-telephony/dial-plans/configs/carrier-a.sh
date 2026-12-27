#!/bin/bash
# carrier-a: a phone carrier's SIP edge (Asterisk) at 198.51.100.10. It takes calls from the office PBX (10.0.10.10)
# for the numbers it serves, in E.164 form only (+ and the country code), answers them with an echo,
# and logs each call's Request-URI in /var/log/asterisk/messages, then its identity headers as they arrived
# (From, P-Asserted-Identity, Privacy) and the caller ID it took from them, with its presentation.
ip addr add 198.51.100.10/24 dev eth1; ip link set eth1 up
ip route replace default via 198.51.100.1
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
user_agent=PYITE-CARRIER-A

[udp]
type=transport
protocol=udp
bind=198.51.100.10:5060

; the office's trunk: calls from 10.0.10.10 are the office PBX's
[office]
type=endpoint
context=from-office
disallow=all
allow=ulaw
direct_media=no
aors=office
[office]
type=aor
contact=sip:10.0.10.10:5060
[office]
type=identify
endpoint=office
match=10.0.10.10
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[globals]
; voice channels the office has bought on this trunk: calls at the same time
CHANNELS=1

[from-office]
; carrier-a carries UK calls only: +44 and the national number without its leading 0
exten => _+44X.,1,Log(NOTICE,carrier-a: call for ${EXTEN} - Request-URI ${CHANNEL(pjsip,request_uri)})
 same => n,Log(NOTICE,carrier-a: identity - From ${PJSIP_HEADER(read,From)} | PAI ${PJSIP_HEADER(read,P-Asserted-Identity)} | Privacy ${PJSIP_HEADER(read,Privacy)} | caller ${CALLERID(all)} pres ${CALLERID(pres)})
 same => n,Set(GROUP()=office)
 same => n,GotoIf($[${GROUP_COUNT(office)} > ${CHANNELS}]?full)
 same => n,Answer()
 same => n,Echo()
 same => n,Hangup()
 same => n(full),Log(NOTICE,carrier-a: all ${CHANNELS} channels in use - refusing ${EXTEN})
 same => n,Hangup(34)
CONF
cat > /etc/asterisk/modules.conf <<'CONF'
[modules]
autoload=yes
noload => chan_iax2.so
noload => res_pjsip_phoneprov.so
CONF
asterisk -f -U asterisk -G asterisk >/var/log/asterisk-console.log 2>&1 &
