# log1 also listens for syslog over TLS (RFC 5425, port 6514), with its own certificate from the lab CA.
# The host's AppArmor profile for rsyslogd also confines the container's rsyslogd: it may read its own
# folder, /etc/rsyslog.d, but not /etc/pyite/ca, so it gets copies there
install -d -m 700 /etc/rsyslog.d/tls
install -m 600 /etc/pyite/ca/ca.crt /etc/pyite/ca/log1.ad.harbor.test.crt /etc/pyite/ca/log1.ad.harbor.test.key /etc/rsyslog.d/tls/
cat > /etc/rsyslog.d/20-office-tls.conf <<'CONF'
global(DefaultNetstreamDriverCAFile="/etc/rsyslog.d/tls/ca.crt"
       DefaultNetstreamDriverCertFile="/etc/rsyslog.d/tls/log1.ad.harbor.test.crt"
       DefaultNetstreamDriverKeyFile="/etc/rsyslog.d/tls/log1.ad.harbor.test.key")
input(type="imtcp" port="6514" StreamDriver.Name="gtls" StreamDriver.Mode="1" StreamDriver.AuthMode="anon")
CONF
rsyslogd -N1 2>&1 | tail -2
systemctl restart rsyslog
sleep 3; ss -ltn | grep ':6514 '
