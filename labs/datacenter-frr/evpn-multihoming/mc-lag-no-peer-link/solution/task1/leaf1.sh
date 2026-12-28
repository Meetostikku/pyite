# LACP bond to h1 with the system MAC and priority both leaves share, placed in MAC-VRF tenant-a (br10)
ip link add bond1 type bond mode 802.3ad lacp_rate fast miimon 100 min_links 1 ad_actor_system 00:00:00:00:01:01 ad_actor_sys_prio 100 2>/dev/null || true
ip link set eth3 down
ip link set eth3 master bond1
ip link set bond1 master br10
ip link set eth3 up
ip link set bond1 up
