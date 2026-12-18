# the mistake: a filter that drops ICMP "fragmentation needed" on its way to server
tc qdisc replace dev eth2 clsact
tc filter replace dev eth2 egress pref 10 protocol ip flower ip_proto icmp type 3 code 4 action drop
