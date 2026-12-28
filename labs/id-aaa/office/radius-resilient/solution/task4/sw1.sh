# Task 4: sw1 sends RADIUS over TLS (RadSec) instead of UDP: a local FreeRADIUS proxy takes hostapd's requests
# on 127.0.0.1 and forwards them to radius1, then radius2, on TCP 2083 with sw1's client certificate
R=/etc/raddb
install -d -m 750 $R/certs/lab
for i in $(seq 30); do
  curl -fs -o $R/certs/lab/ca.crt http://ldap1:8001/sw1/ca.crt && \
  curl -fs -o $R/certs/lab/sw1.crt http://ldap1:8001/sw1/sw1.harbor.test.crt && \
  curl -fs -o $R/certs/lab/sw1.key http://ldap1:8001/sw1/sw1.harbor.test.key && break
  sleep 1
done
chown -R root:radius $R/certs/lab; chmod 640 $R/certs/lab/sw1.key
rm -f $R/sites-enabled/* $R/mods-enabled/eap
cat > $R/clients.conf <<'CONF'
client hostapd {
	ipaddr = 127.0.0.1
	secret = sw1-local-secret
	require_message_authenticator = yes
}
CONF
cat > $R/proxy.conf <<'CONF'
proxy server {
	default_fallback = no
}
home_server radius1 {
	ipaddr = 10.60.0.11
	port = 2083
	type = auth
	proto = tcp
	secret = radsec
	status_check = none
	tls {
		private_key_file = ${certdir}/lab/sw1.key
		certificate_file = ${certdir}/lab/sw1.crt
		ca_file = ${certdir}/lab/ca.crt
		check_cert_cn = radius1.harbor.test
		# RadSec reads each reply into a buffer of this size; the default 1024 can't hold an Access-Challenge
		# that carries a full 1024-byte EAP-TTLS fragment, so the proxy would drop it
		fragment_size = 4096
	}
}
home_server radius2 {
	ipaddr = 10.60.0.12
	port = 2083
	type = auth
	proto = tcp
	secret = radsec
	status_check = none
	tls {
		private_key_file = ${certdir}/lab/sw1.key
		certificate_file = ${certdir}/lab/sw1.crt
		ca_file = ${certdir}/lab/ca.crt
		check_cert_cn = radius2.harbor.test
		fragment_size = 4096
	}
}
home_server_pool radsec {
	type = fail-over
	home_server = radius1
	home_server = radius2
}
realm radsec {
	auth_pool = radsec
}
CONF
cat > $R/sites-enabled/radsec-proxy <<'CONF'
server radsec-proxy {
	listen {
		ipaddr = 127.0.0.1
		port = 1812
		type = auth
	}
	authorize {
		update control {
			&Proxy-To-Realm := radsec
		}
	}
	authenticate {
	}
}
CONF
mkdir -p /var/log/radius; chown radius:radius /var/log/radius
pkill radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done; radiusd -l /var/log/radius/radius.log
sed -i -e 's/^auth_server_addr=10.60.0.11$/auth_server_addr=127.0.0.1/' -e 's/^auth_server_shared_secret=sw1-lab-secret$/auth_server_shared_secret=sw1-local-secret/' \
  -e '/^# second server/,/^auth_server_shared_secret=/d' /etc/hostapd/sw1.conf
pkill hostapd_cli; pkill hostapd; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -dd /etc/hostapd/sw1.conf > /var/log/hostapd.log 2>&1 &
sleep 1; hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh
