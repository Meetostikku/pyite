# Task 3: a second, plain-text record of authentication events (rsyslog's /var/log/auth.log), with
# RFC 3339 time stamps in UTC (AU-8).
systemctl enable --now rsyslog >/dev/null 2>&1
