# Samba's authentication audit: every authentication and authorization, at debug level 3 of the class
# auth_audit, written to syslog as well as Samba's own files (smb.conf(5): log level, logging)
if ! grep -q 'auth_audit' /etc/samba/smb.conf; then
  sed -i '/^\[global\]/a\	logging = syslog@3 file' /etc/samba/smb.conf
  sed -i '/^\[global\]/a\	log level = 1 auth_audit:3' /etc/samba/smb.conf
fi
testparm -s 2>/dev/null | grep -E 'log level|logging'
systemctl restart samba-ad-dc
# and dc1's syslog, all of it, to log1 over TCP
echo '*.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
for i in $(seq 90); do samba-tool domain info 10.60.0.11 >/dev/null 2>&1 && break; sleep 2; done
