# voice: back to the two wired paths, and a copy of every packet down the other one
f=/etc/sdwan/intent.yaml
sed -i 's/^    prefer: \[mpls, inet, lte\]$/    prefer: [mpls, inet]/' $f
grep -q '^    duplicate: true' $f || sed -i '/^    dscp: 46/a\    duplicate: true               # a copy of every packet down the next path in prefer too' $f
sdwan-ctl publish
sleep 8
