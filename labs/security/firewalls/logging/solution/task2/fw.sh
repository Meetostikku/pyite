# Log every new connection to the published server (session-start logging), to group 2
nft flush chain inet fw outside_to_dmz
nft add rule inet fw outside_to_dmz ct state new counter log prefix '"dmz-new "' group 2
nft add rule inet fw outside_to_dmz ip daddr 192.168.2.10 tcp dport 80 accept
nft add rule inet fw outside_to_dmz ip saddr 203.0.113.10 ip daddr 192.168.2.10 tcp dport 22 ct status dnat accept
