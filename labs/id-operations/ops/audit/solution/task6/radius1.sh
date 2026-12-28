# FreeRADIUS logs its sign-in results to syslog, and writes one syslog line per accounting record (linelog)
R=/etc/freeradius/3.0
cat > $R/mods-enabled/acct_syslog <<'CONF'
linelog acct_syslog {
	filename = syslog
	syslog_facility = local5
	syslog_severity = info
	format = "Accounting %{Acct-Status-Type} user=%{User-Name} nas=%{NAS-Identifier} ip=%{NAS-IP-Address} session=%{Acct-Session-Id} station=%{Calling-Station-Id} time=%{%{Acct-Session-Time}:-0}"
}
CONF
sed -i -E '/^\taccounting \{/,/^\t\}/ s/^(\t\t)ok$/\1acct_syslog/' $R/sites-available/default
sed -i -E 's/^(\s*)destination = files/\1destination = syslog/' $R/radiusd.conf
freeradius -C 2>&1 | tail -1
systemctl restart freeradius
echo 'daemon.*,local5.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
