# one firewall manager on srv1: stop the hand-written nftables ruleset first (its stop runs nft flush ruleset)
systemctl disable --now nftables.service
ufw default deny incoming
ufw default allow outgoing
ufw allow 80/tcp
ufw allow 22/tcp
ufw --force enable
systemctl enable ufw.service
