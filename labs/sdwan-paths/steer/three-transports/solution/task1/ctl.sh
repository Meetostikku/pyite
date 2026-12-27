# a third transport, metered: LTE at br1 (192.0.2.2), reaching hq's Internet address; voice may use it last
f=/etc/sdwan/intent.yaml
grep -q '^  lte:' $f || sed -i '/^  inet: {}/a\  lte: {metered: true} # a mobile link, paid by the gigabyte: probed once a second, a last resort' $f
sed -i 's/wan: {mpls: 172.16.0.2, inet: 198.51.100.2}}/wan: {mpls: 172.16.0.2, inet: 198.51.100.2, lte: 198.51.100.2}}   # LTE reaches hq over the Internet/' $f
sed -i 's/wan: {mpls: 172.16.1.2, inet: 203.0.113.2}}/wan: {mpls: 172.16.1.2, inet: 203.0.113.2, lte: 192.0.2.2}}/' $f
sed -i 's/^    prefer: \[mpls, inet\]$/    prefer: [mpls, inet, lte]/' $f
sdwan-ctl publish
sleep 15
