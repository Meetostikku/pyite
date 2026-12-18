# Ticket 3: the tailored profile lives in the tailoring file, so the scan needs it
sed -i 's#^ExecStart=/usr/bin/oscap xccdf eval --profile#ExecStart=/usr/bin/oscap xccdf eval --tailoring-file /srv/scans/srv1-tailoring.xml --profile#' /etc/systemd/system/baseline-scan.service
systemctl daemon-reload
systemctl start baseline-scan.service || true
