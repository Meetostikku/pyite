# Ticket 2: the FTP helper applies to ftp1 again (its set named an old address), so the passive data
# connection arrives as related. No port range is opened.
sed -i 's#elements = { 10.2.30.20 }#elements = { 10.2.30.10 }#' /etc/fw/core.d/30-helpers.nft
nft -f /etc/fw/core.nft
