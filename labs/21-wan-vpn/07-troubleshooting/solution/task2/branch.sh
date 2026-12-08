# branch's outbound SAs were bound to interface ID 24, but ipsec0 carries 42.
sed -i 's/if_id_out = 24/if_id_out = 42/' /etc/swanctl/conf.d/vpn.conf
swanctl --load-all >/dev/null
swanctl --initiate --ike site >/dev/null 2>&1
true
