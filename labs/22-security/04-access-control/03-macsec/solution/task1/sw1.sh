# eth1 leaves the bridge (MACsec needs the port to itself), then macsec0 takes its place
ip link set eth1 nomaster
ip link set eth1 mtu 1532
ip link add link eth1 macsec0 type macsec sci 020000000b010001 encrypt on cipher gcm-aes-128
ip macsec add macsec0 tx sa 0 pn 1 on key 02 b0b1b2b3b4b5b6b7b8b9babbbcbdbebf
ip macsec add macsec0 rx sci 020000000a010001
ip macsec add macsec0 rx sci 020000000a010001 sa 0 pn 1 on key 01 a0a1a2a3a4a5a6a7a8a9aaabacadaeaf
ip link set macsec0 master br0
ip link set macsec0 up
