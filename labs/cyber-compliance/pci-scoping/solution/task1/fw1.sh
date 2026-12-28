# Task 1: the scope, decided from the flows that cross fw1 (seen with tcpdump), as the shop's scope record.
cat > /root/evidence/scope.txt <<'SCOPE'
# PCI DSS scope for the shop, before segmentation. One line per system: name and category
# (cde, connected-to, out-of-scope).
pay1 cde
pos1 cde
fw1 connected-to
office1 cde
inet1 out-of-scope
SCOPE
