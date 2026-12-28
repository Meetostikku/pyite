# Someone opened a hole for the printer vendor by hand: a port forward (table ip vendor) from br2's
# broadband address, port 8080, to the printer, and an accept rule in front of the controller's firewall.
# Remove the port forward and load the controller's firewall again, as the agent last wrote it.
nft delete table ip vendor 2>/dev/null
nft -f /run/sdwan/sdwan_fw.nft
true
