tc qdisc replace dev eth1 clsact
tc filter replace dev eth1 egress protocol mpls_uc prio 1 matchall action mpls modify tc 5
