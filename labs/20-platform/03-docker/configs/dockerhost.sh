#!/usr/bin/env bash
# dockerhost: a Linux host running its own Docker Engine (dockerd) inside this lab node.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.50.10/24 dev eth1

# Docker keeps images and container layers in /var/lib/docker. The node's own root is an overlay
# filesystem, and overlay cannot stack on overlay, so give Docker a small RAM disk.
mkdir -p /var/lib/docker
mountpoint -q /var/lib/docker || mount -t tmpfs -o size=256m tmpfs /var/lib/docker

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down, as the
# official docker:dind image does. Then dockerd can give each container its own limits.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e 's/ / +/g' -e 's/^/+/' </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Start dockerd on its local socket only (no TCP listener), unless it is already running.
if ! [ -S /var/run/docker.sock ] || ! docker info >/dev/null 2>&1; then
  setsid nohup dockerd --host unix:///var/run/docker.sock >/var/log/dockerd.log 2>&1 </dev/null &
fi
for _ in $(seq 60); do docker info >/dev/null 2>&1 && break; sleep 0.5; done

# A 2 MB image built from this node's own BusyBox, so the lab never pulls from a registry.
# Its default command writes the container's hostname into index.html and serves it on port 80.
if ! docker image inspect pyite/tiny >/dev/null 2>&1; then
  rf=$(mktemp -d)
  mkdir -p "$rf/bin" "$rf/lib" "$rf/etc" "$rf/www" "$rf/tmp"
  cp /bin/busybox "$(command -v busybox-extras)" "$rf/bin/"
  cp /lib/ld-musl-*.so.1 "$rf/lib/"
  for a in $(busybox --list); do ln -sf busybox "$rf/bin/$a"; done
  ln -sf busybox-extras "$rf/bin/httpd"
  echo 'root:x:0:0:root:/:/bin/sh' >"$rf/etc/passwd"
  echo 'root:x:0:' >"$rf/etc/group"
  tar -C "$rf" -c . | docker import \
    --change 'ENV PATH=/bin' \
    --change 'CMD ["sh", "-c", "hostname > /www/index.html; exec httpd -f -p 80 -h /www"]' \
    - pyite/tiny >/dev/null
  rm -rf "$rf"
fi
