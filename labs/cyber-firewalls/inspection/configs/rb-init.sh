# rb sends finished checksums toward br1: br1's inline IPS (lab 5) copies frames byte for byte, so a
# checksum the kernel left for "hardware" to fill in would arrive wrong (see that lab's Going deeper fold).
ethtool -K eth2 tx off >/dev/null 2>&1 || true
