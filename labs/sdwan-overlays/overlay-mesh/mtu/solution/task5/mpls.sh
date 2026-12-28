# Task 5: the private WAN between br1 and hq goes silent for a few seconds (every link stays up), then comes back
sleep 20
nft add table ip cut
nft 'add chain ip cut silence { type filter hook forward priority -10; policy accept; }'
nft flush chain ip cut silence
nft add rule ip cut silence ip saddr 172.16.1.2 ip daddr 172.16.0.2 drop
nft add rule ip cut silence ip saddr 172.16.0.2 ip daddr 172.16.1.2 drop
sleep 5
nft delete table ip cut
true
