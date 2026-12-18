# Room for the 32 bytes MACsec adds, so macsec0 keeps a 1500-byte MTU
ip link set eth1 mtu 1532
# r1's secure channel: SCI 02:00:00:00:0a:01 port 1, encrypt with GCM-AES-128
ip link add link eth1 macsec0 type macsec sci 020000000a010001 encrypt on cipher gcm-aes-128
# Transmit SA 0 with r1's key (key ID 01); receive sw1's channel, SA 0, with sw1's key (key ID 02). Lab-local test keys.
ip macsec add macsec0 tx sa 0 pn 1 on key 01 a0a1a2a3a4a5a6a7a8a9aaabacadaeaf
ip macsec add macsec0 rx sci 020000000b010001
ip macsec add macsec0 rx sci 020000000b010001 sa 0 pn 1 on key 02 b0b1b2b3b4b5b6b7b8b9babbbcbdbebf
# The gateway address moves to the protected interface
ip addr del 192.168.10.1/24 dev eth1
ip addr add 192.168.10.1/24 dev macsec0
ip link set macsec0 up
