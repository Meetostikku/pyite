# Task 3: Juice Shop listens on port 3000 on every address; accept it from waf's inner address only
nft -f - <<'NFT'
table inet shop
delete table inet shop
table inet shop {
    chain input {
        type filter hook input priority filter; policy accept;
        iifname "eth1" tcp dport 3000 ip saddr != 192.168.20.1 reject with tcp reset
    }
}
NFT
