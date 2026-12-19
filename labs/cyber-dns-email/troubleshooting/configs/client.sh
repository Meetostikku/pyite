# client: alice's computer at pyite.lab, and the view of one of pyite.lab's customers. Its stub resolver
# asks the validating resolver; alice hands her mail to mta1 with curl's SMTP client.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.10/24 dev eth1
printf "nameserver 10.0.0.53\n" > /etc/resolv.conf
# delv validates on this computer itself, from the same trust anchor the resolver has (pyite.lab's key)
mkdir -p /etc/delv
for i in $(seq 1 60); do
  k=$(timeout 3 dig +short +norec DNSKEY pyite.lab @10.0.0.4 | awk '$1 == 257 {print $1, $2, $3, "\"" $4 $5 $6 $7 $8 "\""}')
  [ -n "$k" ] && break; sleep 1
done
printf 'trust-anchors {\n  pyite.lab. static-key %s;\n};\n' "$k" > /etc/delv/pyite.anchor
