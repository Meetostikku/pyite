mkdir -p /etc/netplan
cat > /etc/netplan/50-srv1.yaml <<'YAML'
network:
  version: 2
  renderer: networkd
  ethernets:
    eth1:
      addresses:
        - 192.168.1.10/24
        - "2001:db8:1::10/64"
      routes:
        - to: default
          via: 192.168.1.1
        - to: default
          via: "2001:db8:1::1"
    eth2:
      addresses:
        - 192.168.3.10/24
      routes:
        - to: 10.30.0.0/24
          via: 192.168.3.1
YAML
chmod 600 /etc/netplan/50-srv1.yaml
netplan generate
