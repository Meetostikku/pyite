# Task 1: security group sg-app on app1 and app2's interfaces: stateful, allow lists only.
# Inbound: TCP 8080 from any member of sg-web. Everything else inbound is dropped; replies to
# connections the VM opened are allowed by connection tracking.
nft -f - <<'NFT'
table inet vpc {
  set sg_web_members { type ipv4_addr; elements = { 10.20.1.10 } }
  set sg_app_ports { type ifname; elements = { "eth4", "eth5" } }
  chain sg_app_in {
  }
  chain forward {
    type filter hook forward priority filter; policy accept;
  }
}
NFT
nft flush chain inet vpc sg_app_in
nft add rule inet vpc sg_app_in ct state established,related accept
nft add rule inet vpc sg_app_in ip saddr @sg_web_members tcp dport 8080 accept comment '"inbound: TCP 8080, source sg-web"'
nft add rule inet vpc sg_app_in counter drop comment '"no rule allows it"'
nft flush chain inet vpc forward
nft add rule inet vpc forward oifname @sg_app_ports jump sg_app_in
