# Ticket 4: a delay emulator left on sw1's port to tick slowed every frame towards tick by 6 ms,
# and nothing the other way. PTP turns half of that asymmetry into clock offset.
tc qdisc del dev eth3 root 2>/dev/null || true
