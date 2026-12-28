# Ticket 4: the public subnet's network ACL blocked 203.0.113.16/28 inbound, a /28 where the design blocks one
# host, 203.0.113.25; the uptime monitor at 203.0.113.20 is in the same /28. Rule 90 now denies the /32 only,
# and stays ahead of the allow rules, so the scanner is still dropped first.
h=$(nft -a list chain inet vpc nacl_public_in | sed -n 's/.*"rule 90:.*# handle \([0-9]*\)$/\1/p')
nft replace rule inet vpc nacl_public_in handle $h ip saddr 203.0.113.25 counter drop comment '"rule 90: deny all from 203.0.113.25/32"'
