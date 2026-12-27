# srv1: the server you administer. It was cloned from a template and has only a hand-typed address so far.
# Docker bind-mounts these three files into every container; a real server owns them, so unmount them first
# (hostnamectl and systemd-resolved replace them by renaming, which a bind mount refuses).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset                    # the container runtime's own DNS rules; this host has no firewall yet
printf 'debian-template\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tdebian-template\n\n::1\tlocalhost ip6-localhost ip6-loopback\nff02::1\tip6-allnodes\nff02::2\tip6-allrouters\n' > /etc/hosts
ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; done
# udev tells NetworkManager and systemd-networkd that a device is ready. Only this node's own network devices:
# /sys/class/net is per network namespace (an unfiltered trigger would replay every device of the VM).
systemctl start systemd-udevd
udevadm trigger --subsystem-match=net --action=add --settle
# PYITE: eth0 is the lab's management link, and no automatic "Wired connection" profiles
mkdir -p /etc/NetworkManager/conf.d
printf '[main]\nno-auto-default=*\n\n[keyfile]\nunmanaged-devices=interface-name:eth0\n' > /etc/NetworkManager/conf.d/90-pyite-lab.conf
systemctl enable --now systemd-resolved.service NetworkManager.service 2>/dev/null
# the address and gateway someone typed by hand: they work, and they are gone at the next boot
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1 dev eth1
mkdir -p /root/answers
