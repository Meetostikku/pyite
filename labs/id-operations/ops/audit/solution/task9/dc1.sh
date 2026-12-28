# dc1 sends over TLS instead of plain TCP, and checks that the other end is log1 (x509/name)
mkdir -p /etc/rsyslog.d/tls; curl -fs -o /etc/rsyslog.d/tls/harbor-log-ca.crt http://log1.ad.harbor.test/ca.crt
cat > /etc/rsyslog.d/90-office.conf <<'CONF'
global(DefaultNetstreamDriverCAFile="/etc/rsyslog.d/tls/harbor-log-ca.crt")
*.* action(type="omfwd" target="log1.ad.harbor.test" port="6514" protocol="tcp"
           StreamDriver="gtls" StreamDriverMode="1" StreamDriverAuthMode="x509/name"
           StreamDriverPermittedPeers="log1.ad.harbor.test")
CONF
rsyslogd -N1 2>&1 | tail -2
systemctl restart rsyslog
