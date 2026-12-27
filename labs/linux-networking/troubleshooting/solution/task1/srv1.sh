sed -i '/- to: 192.168.5.0\/24/,+1d' /etc/netplan/50-srv1.yaml
netplan apply
