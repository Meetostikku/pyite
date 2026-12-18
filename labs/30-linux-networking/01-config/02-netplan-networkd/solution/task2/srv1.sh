systemctl disable --now NetworkManager.service
systemctl enable --now systemd-networkd.service
netplan apply
