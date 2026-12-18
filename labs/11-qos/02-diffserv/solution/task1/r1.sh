tc qdisc add dev eth1 clsact 2>/dev/null || true
tc filter replace dev eth1 ingress pref 10 handle 1 protocol ip flower action pedit ex munge ip dsfield set 0xb8 retain 0xfc pipe action csum ip
