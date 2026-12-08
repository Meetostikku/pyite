# A clsact qdisc gives eth1 an ingress and an egress hook for filters
tc qdisc replace dev eth1 clsact
# Copy every frame, in both directions, to eth3 (the IDS). mirror copies; redirect would steal.
tc filter replace dev eth1 ingress pref 1 matchall action mirred egress mirror dev eth3
tc filter replace dev eth1 egress pref 1 matchall action mirred egress mirror dev eth3
