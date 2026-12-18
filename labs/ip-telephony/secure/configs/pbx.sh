#!/bin/bash
# pbx: Asterisk with two phones (1001 alice, 1002 bob) on plain UDP, an echo test (600).
# At boot it also makes this lab's own certificate authority (CA) and a certificate for the PBX,
# 10.0.10.10, signed by it; the keys are new on every deploy and never leave the lab. The CA's
# certificate (public, no key) is on the PBX's provisioning page, http://10.0.10.10/provision/ca.crt
# (the web server on port 80 is the node's own, serving /srv).
ip addr add 10.0.10.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.10.1
K=/etc/asterisk/keys
mkdir -p $K /srv/provision
if [ ! -s $K/pbx.crt ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/O=PYITE office/CN=PYITE office lab CA" \
    -keyout $K/ca.key -out $K/ca.crt 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/O=PYITE office/CN=pbx.office.lab" \
    -keyout $K/pbx.key -out $K/pbx.csr 2>/dev/null
  printf 'subjectAltName=IP:10.0.10.10,DNS:pbx.office.lab\nextendedKeyUsage=serverAuth\n' > $K/pbx.ext
  openssl x509 -req -in $K/pbx.csr -CA $K/ca.crt -CAkey $K/ca.key -CAcreateserial -days 30 \
    -extfile $K/pbx.ext -out $K/pbx.crt 2>/dev/null
  chown -R asterisk:asterisk $K; chmod 600 $K/*.key
fi
cp $K/ca.crt /srv/provision/ca.crt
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
rewrite_contact=yes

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
; 1001 and 1002 ring the phone registered for that number for up to 20 s
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},20)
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
: > /etc/asterisk/musiconhold.conf
cat > /etc/asterisk/modules.conf <<'CONF'
[modules]
autoload=yes
noload => chan_iax2.so
noload => res_pjsip_phoneprov.so
CONF
asterisk -f -U asterisk -G asterisk >/var/log/asterisk-console.log 2>&1 &
