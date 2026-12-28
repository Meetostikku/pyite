# Task 3: noc1 takes the devices' syslog and raises an alert for every use of an emergency account
cat > /etc/rsyslog.d/50-devices.conf <<'CONF'
module(load="imudp")
input(type="imudp" port="514" ruleset="devices")
ruleset(name="devices") {
	action(type="omfile" file="/var/log/devices.log")
	if ($msg contains "emergency") then {
		action(type="omfile" file="/var/log/break-glass-alerts.log")
	}
}
CONF
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
