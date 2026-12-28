# srv1's authentication messages to log1 over TCP: sshd logs to the facility auth (sshd_config SyslogFacility, AUTH by default), PAM and SSSD to authpriv
echo 'auth,authpriv.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
