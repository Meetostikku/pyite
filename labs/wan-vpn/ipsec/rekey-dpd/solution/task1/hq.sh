# hq: rekey the child SA every 60 seconds (normally an hour) so a rekey can be watched. The IKE
# daemon on hq starts each rekey; the old SA lives on until the new one is installed.
grep -q 'rekey_time = 60s' /etc/swanctl/conf.d/branch-vti.conf || \
  sed -i 's/^\(        esp_proposals = aes256gcm16-ecp256\)$/\1\n        rekey_time = 60s/' /etc/swanctl/conf.d/branch-vti.conf
swanctl --load-conns
