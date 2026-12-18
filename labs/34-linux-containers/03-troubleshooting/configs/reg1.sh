# reg1: the lab's container registry (Debian's docker-registry, the CNCF Distribution registry), on port 5000.
# It starts with alpine 3.20, loaded from the archive baked into the lab image, so no lab ever pulls from the
# internet. srv1 pushes the office's own images here when it starts.
ip link set eth1 mtu 1500
ip addr add 192.168.1.30/24 dev eth1
cd /

# systemctl only works once systemd has finished starting the container.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1

# A lab registry: plain HTTP on the LAN and no logins (Debian's default config asks for an htpasswd login).
sed -i '/^auth:/,/^[a-z]/{/^auth:/d;/^  /d}' /etc/docker/registry/config.yml
systemctl enable --now docker-registry.service >/dev/null 2>&1
for t in $(seq 30); do curl -sf http://localhost:5000/v2/ >/dev/null && break; sleep 1; done

# Seed it: load the baked archive, push it under the registry's own name, then drop reg1's local copy.
if ! curl -sf http://localhost:5000/v2/library/alpine/tags/list | grep -q '"3.20"'; then
  podman load -q -i /opt/pyite/images/alpine-3.20.tar >/dev/null
  podman tag docker.io/library/alpine:3.20 localhost:5000/library/alpine:3.20
  podman push -q --tls-verify=false localhost:5000/library/alpine:3.20
  podman rmi -a -f >/dev/null 2>&1
fi
