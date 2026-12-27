# Task 1: the tailored scan as a service, and a timer that runs it every day
cat > /etc/systemd/system/baseline-scan.service <<'UNIT'
[Unit]
Description=Scan srv1 against its tailored STIG profile

[Service]
Type=oneshot
ExecStartPre=-/usr/bin/cp /srv/scans/latest.xml /srv/scans/previous.xml
ExecStart=/usr/bin/oscap xccdf eval --tailoring-file /srv/scans/srv1-tailoring.xml --profile xccdf_lab.pyite_profile_stig_srv1 --results /srv/scans/latest.xml --report /srv/scans/latest.html /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
SuccessExitStatus=2
StandardOutput=null
StandardError=journal
ExecStartPost=/usr/bin/sh -c 'echo "failed rules: $$(grep -o "<result>fail</result>" /srv/scans/latest.xml | wc -l)" >&2'
UNIT
cat > /etc/systemd/system/baseline-scan.timer <<'UNIT'
[Unit]
Description=Daily baseline scan of srv1

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now baseline-scan.timer
systemctl start baseline-scan.service
