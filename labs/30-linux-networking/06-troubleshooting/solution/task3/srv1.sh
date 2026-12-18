grep -q 'ip saddr 192.168.5.20 tcp dport 8443 accept' /etc/nftables.conf || \
  sed -i 's/^\t\ttcp dport 80 accept$/\t\ttcp dport 80 accept\n\t\tip saddr 192.168.5.20 tcp dport 8443 accept/' /etc/nftables.conf
nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
