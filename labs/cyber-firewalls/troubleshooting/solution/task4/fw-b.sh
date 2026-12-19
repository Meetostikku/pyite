# Ticket 4: the plan says the DMZ fails open, so the DMZ's queue rules get bypass: while Suricata is away
# (the nightly rule update), the kernel accepts those packets instead of dropping them.
sed -i 's#queue num 0$#queue num 0 bypass#' /etc/fw/site.d/60-ips.nft
nft -f /etc/fw/site.nft
