# New keys on association number 1: receive first, then transmit. Lab-local test keys.
ip macsec add macsec0 rx sci 020000000b010001 sa 1 pn 1 on key 12 d0d1d2d3d4d5d6d7d8d9dadbdcdddedf
ip macsec add macsec0 tx sa 1 pn 1 on key 11 c0c1c2c3c4c5c6c7c8c9cacbcccdcecf
ip link set macsec0 type macsec encodingsa 1
