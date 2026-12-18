# Ticket 4: a rule left from a support session accepts everything from the outside to srv1. Remove it
# from the file fw1 loads at boot, and load the file.
sed -i '/support session, ticket 4471/d' /etc/nftables.conf
nft -f /etc/nftables.conf
