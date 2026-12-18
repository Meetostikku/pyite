ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
# --- RADIUS (FreeRADIUS): r1 is a client with a shared secret; bob is a central account
cat >> /etc/raddb/clients.conf <<'CONF'
client r1 {
	ipaddr = 192.168.2.1
	secret = lab-radius-secret
	# r1 doesn't send a Message-Authenticator with its requests (see the BlastRADIUS note)
	require_message_authenticator = no
}
CONF
# Timetra-Profile is Nokia's vendor-specific attribute: it tells r1 which role bob gets
sed -i '1i bob Cleartext-Password := "bob-lab-pass"\n\tTimetra-Profile := "viewer"\n' /etc/raddb/mods-config/files/authorize
sed -i 's/^\tauth = no/\tauth = yes/' /etc/raddb/radiusd.conf   # log every login, OK or not
# the image's EAP module needs TLS certificates this lab doesn't use; without them radiusd won't start
rm -f /etc/raddb/mods-enabled/eap
radiusd
# --- NTP (chrony): serve this machine's clock to the lab at stratum 8, never adjust it
cat > /etc/chrony/noc.conf <<'CONF'
local stratum 8
allow 192.168.0.0/16
CONF
chronyd -x -f /etc/chrony/noc.conf
