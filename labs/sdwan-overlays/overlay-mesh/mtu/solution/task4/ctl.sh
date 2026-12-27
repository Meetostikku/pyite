# Task 4: BFD on every BGP session of the default segment, published to every edge
grep -q '^bfd: true' /etc/sdwan/intent.yaml || { sed -i '/^bfd:/d' /etc/sdwan/intent.yaml; echo 'bfd: true' >> /etc/sdwan/intent.yaml; }
sdwan-ctl publish
