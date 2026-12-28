#!/bin/bash
# vrouter: vpc-app's router, the software-defined network a cloud runs for you. You never log in to it in a real
# cloud; here its node agent applies what cloudsync derives from the API (route tables, the attachment's link,
# security groups) and logs each command to /var/log/cloudsync.log.
# Ports: eth1 app1 (subnet app), eth4 db1 (subnet data), eth2 the transit gateway attachment, eth3 the control network.
# MTUs as AWS documents them: 9001 inside the VPC (jumbo frames), 8500 on the transit gateway attachment.
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.21/24 dev eth3
ip link set eth3 mtu 1500 up
ip link set eth1 mtu 9001 up
ip link set eth4 mtu 9001 up
ip link set eth2 mtu 8500 up
# Built by hand, not by cloudsync: app1's security group has no rule for ICMP "fragmentation needed", which AWS says
# Path MTU Discovery needs. cloudsync's security groups pass every ICMP error that belongs to a connection they
# track, so this table stands in for the missing rule (cloud-multicloud-net-mtu-path).
nft -f - <<'NFT'
table inet no-pmtud {
  chain forward {
    type filter hook forward priority filter - 5; policy accept;
    oifname "eth1" icmp type destination-unreachable icmp code frag-needed counter drop comment "app1's security group: no ICMP fragmentation-needed rule"
  }
}
NFT
setsid nohup pyite-cloudsync-agent --node vrouter >/dev/null 2>&1 < /dev/null &
