# Task 2 (srv1): send the auth and authpriv facilities (sshd, PAM, sudo) to siem over TCP, in the
# traditional syslog format, and keep writing them to /var/log/auth.log as before
cat > /etc/rsyslog.d/60-siem.conf <<'CONF'
auth,authpriv.*  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
                        template="RSYSLOG_TraditionalForwardFormat"
                        queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl restart rsyslog
