# branch offered only AES-128 with DH group 14 (modp2048); hq accepts AES-256-GCM with ECP-256.
sed -i 's/proposals = aes128gcm16-prfsha256-modp2048/proposals = aes256gcm16-prfsha256-ecp256/' /etc/swanctl/conf.d/vpn.conf
swanctl --load-all >/dev/null
swanctl --initiate --ike site >/dev/null 2>&1
true
