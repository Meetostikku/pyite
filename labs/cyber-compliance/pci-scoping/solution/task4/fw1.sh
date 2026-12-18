# Task 4: the scope after segmentation, with the test that supports it.
cat > /root/evidence/scope-after.txt <<'SCOPE'
# PCI DSS scope for the shop, after segmentation (segmentation test: office1:/root/evidence/segmentation-office1.txt)
pay1 cde
pos1 cde
fw1 connected-to
office1 out-of-scope
inet1 out-of-scope
SCOPE
