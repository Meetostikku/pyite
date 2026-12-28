# tac_plus-ng's accounting file, one record per command, read line by line (imfile) and sent to log1 over TCP
cat > /etc/rsyslog.d/50-tacacs.conf <<'CONF'
module(load="imfile")
input(type="imfile" File="/var/log/tac_plus-ng/acct.log" Tag="tacacs-acct:" Facility="local6" Severity="info")
input(type="imfile" File="/var/log/tac_plus-ng/access.log" Tag="tacacs-access:" Facility="local6" Severity="info")
local6.* @@log1.ad.harbor.test:514
CONF
rsyslogd -N1 2>&1 | tail -1
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
