# log1 receives the office's logs: UDP and TCP port 514, one file per sending host
cat > /etc/rsyslog.d/10-office.conf <<'CONF'
# the office's logs, from the network: UDP and TCP port 514 (RFC 5426, RFC 6587)
module(load="imudp")
input(type="imudp" port="514")
module(load="imtcp")
input(type="imtcp" port="514")
# one file per sending host, by the name in each message
template(name="office-per-host" type="string" string="/var/log/office/%HOSTNAME%.log")
if $fromhost-ip != "127.0.0.1" then {
  action(type="omfile" dynaFile="office-per-host")
  stop
}
CONF
mkdir -p /var/log/office
rsyslogd -N1 2>&1 | tail -2
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
sleep 5; ss -lntup | grep ':514 '
