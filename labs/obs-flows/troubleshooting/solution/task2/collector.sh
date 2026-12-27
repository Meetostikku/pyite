# Task 2: nfacctd counted the samples without scaling them up: eth4 meters 1 packet in 100. Renormalize, and
# restart nfacctd (it then needs the templates again: edge, below)
grep -q '^nfacctd_renormalize' /etc/pmacct/nfacctd.conf || sed -i 's/^nfacctd_port: 2100$/&\nnfacctd_renormalize: true/' /etc/pmacct/nfacctd.conf
p=$(cat /run/nfacctd.pid 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null; while pgrep -x nfacctd >/dev/null; do sleep 0.2; done
nfacctd -f /etc/pmacct/nfacctd.conf
