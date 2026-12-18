# run the nightly job confined: aa-exec puts it into profile sales-report in this node's namespace
cat > /etc/systemd/system/sales-report.service <<'EOU'
[Unit]
Description=Sum the day's sales into /srv/reports/daily.txt
Requires=pyite-apparmor.service
After=pyite-apparmor.service

[Service]
Type=oneshot
EnvironmentFile=/run/pyite-apparmor.env
ExecStart=/usr/bin/aa-exec -n ${AA_NS} -p sales-report -- /usr/local/bin/sales-report
EOU
systemctl daemon-reload
systemctl start sales-report.service
