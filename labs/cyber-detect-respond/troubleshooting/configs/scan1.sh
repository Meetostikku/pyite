# scan1: the security team's vulnerability scanner on its LAN (AlmaLinux 10). Every night at 02:00 its timer
# runs /usr/local/bin/vuln-scan, which logs in to each server over SSH with the scanner's key (a lab test key,
# made for this lab only), runs OpenSCAP there with oscap-ssh and AlmaLinux's OVAL data baked into the image,
# and writes /srv/scans/<server>-latest.xml and .html (the lab's "Scan reports" page).
ip link set eth1 mtu 1500
ip addr add 192.168.40.40/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.40.1
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACBUhJHDjo5KFkZQrICAFD+f6etvStzhE42emMgdsqNIpAAAAKCJPivNiT4r
zQAAAAtzc2gtZWQyNTUxOQAAACBUhJHDjo5KFkZQrICAFD+f6etvStzhE42emMgdsqNIpA
AAAECmJreI6FuogapyzVAZ0uA12bxzJj1hqemXiUCAC5YSYlSEkcOOjkoWRlCsgIAUP5/p
629K3OETjZ6YyB2yo0ikAAAAGXJvb3RAc2NhbjEgKGxhYiB0ZXN0IGtleSkBAgME
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
[ -f /root/.ssh/config ] || cat > /root/.ssh/config <<'CONF'
# The servers the scanner logs in to
Host app1
  HostName 192.168.30.12
Host app2
  HostName 192.168.30.12
Host app1 app2 192.168.30.*
  User root
  StrictHostKeyChecking accept-new
  BatchMode yes
  ConnectTimeout 5
CONF

mkdir -p /srv/scans
systemctl is-active --quiet scan-reports.service ||
  systemd-run --quiet --unit=scan-reports --property=Restart=always \
    python3 -m http.server 8000 --bind 127.0.0.1 --directory /srv/scans

# The nightly scan
cat > /usr/local/bin/vuln-scan <<'SH'
#!/bin/bash
# vuln-scan: scan every server in the list with AlmaLinux's OVAL data; keep the newest results and report
# as <server>-latest, and a dated copy of each results file
oval=/opt/pyite/vulndata/org.almalinux.alsa-10.xml
for h in app1 app2; do
  if err=$(oscap-ssh root@$h 22 oval eval --results /srv/scans/$h-latest.xml --report /srv/scans/$h-latest.html $oval 2>&1 >/dev/null); then
    cp /srv/scans/$h-latest.xml /srv/scans/$h-$(date -u +%Y%m%dT%H%M%SZ).xml
    echo "$h: scanned, results in /srv/scans/$h-latest.xml"
  else
    echo "$h: scan failed: $(echo "$err" | tail -n 1)"
  fi
done
SH
chmod 755 /usr/local/bin/vuln-scan
cat > /etc/systemd/system/vuln-scan.service <<'UNIT'
[Unit]
Description=Nightly vulnerability scan of the servers

[Service]
Type=oneshot
ExecStart=/usr/local/bin/vuln-scan
UNIT
cat > /etc/systemd/system/vuln-scan.timer <<'UNIT'
[Unit]
Description=Nightly vulnerability scan

[Timer]
OnCalendar=*-*-* 02:00:00

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now vuln-scan.timer >/dev/null 2>&1

# Last night's scan: run once at the start, when both servers answer
mkdir -p /usr/local/libexec
cat > /usr/local/libexec/first-scan <<'SH'
#!/bin/bash
for a in 192.168.30.11 192.168.30.12; do
  for i in $(seq 120); do ssh -n root@$a test -e /var/lib/pyite/ready 2>/dev/null && break; sleep 2; done
done
systemctl start vuln-scan.service
SH
chmod 755 /usr/local/libexec/first-scan
[ -e /srv/scans/app1-latest.xml ] || systemctl is-active --quiet first-scan.service ||
  systemd-run --quiet --unit=first-scan /usr/local/libexec/first-scan
true
