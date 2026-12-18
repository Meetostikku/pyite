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
YAML
chmod 600 /etc/netplan/60-bond.yaml
netplan apply
