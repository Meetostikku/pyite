grep -q 'ip saddr 192.168.10.20 tcp dport 22 accept' /etc/nftables.conf || \
  sed -i 's/^\t\ttcp dport 80 accept$/\t\ttcp dport 80 accept\n\t\tip saddr 192.168.10.20 tcp dport 22 accept/' /etc/nftables.conf
nft -f /etc/nftables.conf
