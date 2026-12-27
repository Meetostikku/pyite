echo 'net.ipv4.icmp_echo_ignore_all = 1' > /etc/sysctl.d/90-no-ping.conf
sed -i 's/^net\.ipv4\.icmp_echo_ignore_all = 0$/# net.ipv4.icmp_echo_ignore_all = 0  (now set in 90-no-ping.conf)/' /etc/sysctl.d/99-local.conf
systemctl restart systemd-sysctl
