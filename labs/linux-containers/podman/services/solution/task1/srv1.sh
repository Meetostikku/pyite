cat > /etc/containers/systemd/clock.container <<'EOF2'
[Unit]
Description=The clock container: prints the time every 10 seconds

[Container]
Image=reg1:5000/library/alpine:3.20
Exec=sh -c 'while :; do date; sleep 10; done'
EOF2
systemctl daemon-reload
systemctl start clock.service
sleep 2
