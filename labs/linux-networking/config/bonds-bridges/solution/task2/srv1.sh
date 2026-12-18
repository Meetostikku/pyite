cat > /etc/netplan/60-bond.yaml <<'YAML'
network:
  version: 2
  renderer: networkd
  ethernets:
    eth3: {}
    eth4: {}
  bonds:
    bond0:
      interfaces: [eth3, eth4]
      parameters:
        mode: active-backup
        primary: eth3
        mii-monitor-interval: 100ms
  bridges:
    br0:
      interfaces: [bond0]
      addresses: [192.168.4.10/24]
      parameters:
        stp: false
YAML
chmod 600 /etc/netplan/60-bond.yaml
netplan apply
