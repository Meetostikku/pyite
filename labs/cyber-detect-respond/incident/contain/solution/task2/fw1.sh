# Task 2: quarantine srv1. Its log lines may still go to siem, the analyst on siem may still SSH in,
# and everything else to or from srv1 is logged and dropped. Connections already open stay open
# (the established rule), which is why Task 3 ends the attacker's session on srv1 itself.
nft list chain inet fw quarantine >/dev/null 2>&1 || {
nft add chain inet fw quarantine
nft add rule inet fw quarantine ct state established,related accept
nft add rule inet fw quarantine ip saddr 192.168.20.10 ip daddr 192.168.40.10 tcp dport 514 accept
nft add rule inet fw quarantine ip saddr 192.168.40.10 ip daddr 192.168.20.10 tcp dport 22 accept
nft add rule inet fw quarantine counter log group 1 prefix '"IR-1 quarantine "' drop
nft add rule inet fw forward ip saddr 192.168.20.10 jump quarantine
nft add rule inet fw forward ip daddr 192.168.20.10 jump quarantine
}
