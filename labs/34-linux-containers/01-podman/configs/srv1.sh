# srv1: the server where you run containers with Podman. It has no route to the internet: the only registry
# it can reach is reg1, the lab registry on the LAN.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers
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

# deploy: a normal user (no sudo) for the rootless parts; linger so their systemd user manager runs without a login.
id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash deploy
loginctl enable-linger deploy

# --- lab 1 (run) ----------------------------------------------------------------------------------------------
# A job someone ran yesterday; it stopped with an error and nobody removed it.
if ! podman container exists nightly-import; then
  podman run --name nightly-import reg1:5000/library/alpine:3.20 \
    sh -c 'echo "import: reading /data/orders.csv"; echo "import: cannot open /data/orders.csv: No such file or directory" >&2; exit 3' >/dev/null 2>&1
fi

# --- lab 2 (images) -------------------------------------------------------------------------------------------
mkdir -p /root/motd
cat > /root/motd/motd.txt <<'EOF2'
Welcome to srv1. Maintenance window: Sundays 02:00-04:00 UTC.
EOF2
cat > /root/motd/Containerfile <<'EOF2'
# The message-of-the-day image: alpine plus one text file.
FROM reg1:5000/library/alpine:3.20
COPY motd.txt /etc/motd
CMD ["cat", "/etc/motd"]
EOF2

# --- lab 3 (volumes) ------------------------------------------------------------------------------------------
mkdir -p /srv/www
echo "srv1 status page: all services up" > /srv/www/index.html
install -d -o deploy -g deploy /home/deploy/out

# --- lab 4 (services) -----------------------------------------------------------------------------------------
mkdir -p /etc/containers/systemd
