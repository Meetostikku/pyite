# srv1: the office's container server, with three tickets open against it. It has no route to the internet:
# the only registry it can reach is reg1, the lab registry on the LAN.
# Every app and image here was made for the PYITE lab: small shell scripts on alpine 3.20, built at start from the
# sources in /opt/office and pushed to reg1, so the services pull them from there.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
cd /

# systemctl only works once systemd has finished starting the container.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1

# reg1 speaks plain HTTP (no TLS certificate in the lab): tell Podman so (containers-registries.conf(5)).
mkdir -p /etc/containers/registries.conf.d
cat > /etc/containers/registries.conf.d/50-reg1.conf <<'EOF2'
# The lab registry on reg1. insecure: it serves plain HTTP, without TLS.
[[registry]]
location = "reg1:5000"
insecure = true
EOF2

# Wait for reg1's registry to hold the base image (reg1 seeds it at start).
for t in $(seq 90); do curl -sf http://reg1:5000/v2/library/alpine/tags/list 2>/dev/null | grep -q '"3.20"' && break; sleep 1; done

# deploy: a normal user (no sudo) who runs the reports container rootless; linger so their systemd user manager
# runs without a login.
id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash deploy
loginctl enable-linger deploy

# --- the office's images: sources in /opt/office/<app>, pushed to reg1:5000/office/<app>:1.0 ----------------
mkdir -p /opt/office/orders-sync /opt/office/status-page /opt/office/report-export

cat > /opt/office/orders-sync/orders-sync <<'EOF2'
#!/bin/sh
# orders-sync: made for the PYITE lab. Pretends to send the shop's new orders to the warehouse in batches.
# Settings, from the environment: WAREHOUSE_URL (where to send them, required), SYNC_INTERVAL (seconds, default 10).
: "${SYNC_INTERVAL:=10}"
if [ -z "$WAREHOUSE_URL" ]; then
  echo "orders-sync: error: no warehouse address configured (WAREHOUSE_URL is empty)" >&2
  exit 1
fi
echo "orders-sync: started; sending orders to $WAREHOUSE_URL every ${SYNC_INTERVAL}s"
n=0
while :; do
  n=$((n + 1))
  echo "orders-sync: batch $n sent to $WAREHOUSE_URL"
  sleep "$SYNC_INTERVAL"
done
EOF2
cat > /opt/office/orders-sync/Containerfile <<'EOF2'
# orders-sync: alpine plus one script (made for the PYITE lab).
FROM reg1:5000/library/alpine:3.20
COPY orders-sync /usr/local/bin/orders-sync
RUN chmod 755 /usr/local/bin/orders-sync
CMD ["/usr/local/bin/orders-sync"]
EOF2

cat > /opt/office/status-page/status-page <<'EOF2'
#!/bin/sh
# status-page: made for the PYITE lab. Serves /srv/status/index.html over HTTP on port 8080, one request at a time,
# with busybox nc (alpine's busybox has no web server).
echo "status-page: serving /srv/status/index.html on port 8080"
exec nc -lk -p 8080 -e /usr/local/bin/status-reply
EOF2
cat > /opt/office/status-page/status-reply <<'EOF2'
#!/bin/sh
# status-reply: answers one HTTP request with the status page (made for the PYITE lab).
read -r request
echo "status-page: $request" >&2
printf 'HTTP/1.0 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n'
cat /srv/status/index.html
EOF2
cat > /opt/office/status-page/Containerfile <<'EOF2'
# status-page: alpine plus two scripts (made for the PYITE lab).
FROM reg1:5000/library/alpine:3.20
COPY status-page status-reply /usr/local/bin/
RUN chmod 755 /usr/local/bin/status-page /usr/local/bin/status-reply
EXPOSE 8080
CMD ["/usr/local/bin/status-page"]
EOF2

cat > /opt/office/report-export/report-export <<'EOF2'
#!/bin/sh
# report-export: made for the PYITE lab. Every 10 seconds, writes the latest orders report to /exports/orders-report.txt.
echo "report-export: started as $(id -un) (uid $(id -u)); writing /exports/orders-report.txt every 10s"
while :; do
  if { echo "orders report"; date; } > /exports/orders-report.txt.new && mv /exports/orders-report.txt.new /exports/orders-report.txt; then
    echo "report-export: report written"
  else
    echo "report-export: error: could not write the report; trying again in 10s" >&2
  fi
  sleep 10
done
EOF2
cat > /opt/office/report-export/Containerfile <<'EOF2'
# report-export: alpine plus one script, run as its own user, not root (made for the PYITE lab).
FROM reg1:5000/library/alpine:3.20
RUN adduser -D -u 1000 reporter && mkdir -p /exports
COPY report-export /usr/local/bin/report-export
RUN chmod 755 /usr/local/bin/report-export
USER reporter
CMD ["/usr/local/bin/report-export"]
EOF2

for app in orders-sync status-page report-export; do
  if ! curl -sf http://reg1:5000/v2/office/$app/tags/list 2>/dev/null | grep -q '"1.0"'; then
    podman build -q -t reg1:5000/office/$app:1.0 /opt/office/$app >/dev/null 2>&1
    podman push -q reg1:5000/office/$app:1.0 >/dev/null 2>&1
  fi
done
# Drop the local copies, so each service pulls its image from reg1 like a real deployment would.
podman rmi -a -f >/dev/null 2>&1

# --- the orders sync service (root, Quadlet) ------------------------------------------------------------------
mkdir -p /etc/orders-sync /etc/containers/systemd
cat > /etc/orders-sync/orders-sync.env <<'EOF2'
# orders-sync settings (orders-sync was made for the PYITE lab)
WAREHOUSE_URL=http://warehouse.lab.example/api/orders
EOF2
cat > /etc/containers/systemd/orders-sync.container <<'EOF2'
[Unit]
Description=Orders sync: sends new orders to the warehouse (made for the PYITE lab)

[Container]
Image=reg1:5000/office/orders-sync:1.0
ContainerName=orders-sync
Environment=SYNC_INTERVAL=10

[Service]
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF2

# --- the status page (root, Quadlet) ----------------------------------------------------------------------------
mkdir -p /srv/status
cat > /srv/status/index.html <<'EOF2'
<html><body><h1>Office status</h1><p>Shop: up. Warehouse: up.</p></body></html>
EOF2
cat > /etc/containers/systemd/status-page.container <<'EOF2'
[Unit]
Description=The office status page on port 8080 (made for the PYITE lab)

[Container]
Image=reg1:5000/office/status-page:1.0
ContainerName=status-page
Volume=/srv/status:/srv/status:ro
PublishPort=127.0.0.1:8080:8080

[Service]
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF2

systemctl daemon-reload
timeout 120 systemctl start status-page.service >/dev/null 2>&1
timeout 120 systemctl start orders-sync.service >/dev/null 2>&1

# --- the report export (rootless, deploy's Quadlet) -------------------------------------------------------------
install -d -o deploy -g deploy -m 755 /home/deploy/exports /home/deploy/.config /home/deploy/.config/containers \
  /home/deploy/.config/containers/systemd
cat > /home/deploy/.config/containers/systemd/report-export.container <<'EOF2'
[Unit]
Description=The orders report export, run by deploy (made for the PYITE lab)

[Container]
Image=reg1:5000/office/report-export:1.0
ContainerName=report-export
Volume=/home/deploy/exports:/exports

[Service]
Restart=on-failure

[Install]
WantedBy=default.target
EOF2
chown deploy:deploy /home/deploy/.config/containers/systemd/report-export.container
for t in $(seq 60); do [ -S /run/user/$(id -u deploy)/bus ] && break; sleep 1; done
runuser -u deploy -- env XDG_RUNTIME_DIR=/run/user/$(id -u deploy) sh -c \
  'systemctl --user daemon-reload; timeout 120 systemctl --user start report-export.service' >/dev/null 2>&1
true
