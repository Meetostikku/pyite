cat > /etc/systemd/system/maintenance.target <<'UNIT'
[Unit]
Description=Maintenance: the basic system, no services for users
Requires=basic.target
After=basic.target
AllowIsolate=yes
UNIT
systemctl daemon-reload
systemctl isolate maintenance.target
