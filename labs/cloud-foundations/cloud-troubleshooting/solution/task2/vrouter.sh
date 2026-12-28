# Ticket 2: sg-app's inbound rule names the web tier's group as its source again, as the design says.
nft flush chain inet vpc sg_app_in
nft add rule inet vpc sg_app_in ct state established,related accept
nft add rule inet vpc sg_app_in ip saddr @sg_web_members tcp dport 8080 accept comment '"inbound rule 1: TCP 8080"'
nft add rule inet vpc sg_app_in counter drop comment '"no rule allows it"'
