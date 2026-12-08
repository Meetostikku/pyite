ip link show shared >/dev/null 2>&1 || ip link add shared type vrf table 200
ip link set shared up
ip route replace table 200 unreachable default metric 4278198272
ip link show dum0 >/dev/null 2>&1 || ip link add dum0 type dummy
ip link set dum0 master shared up
ip addr replace 172.16.100.1/24 dev dum0

ip link show blue >/dev/null 2>&1 || ip link add blue type vrf table 201
ip link set blue up
ip route replace table 201 unreachable default metric 4278198272
ip link show dum1 >/dev/null 2>&1 || ip link add dum1 type dummy
ip link set dum1 master blue up
ip addr replace 172.16.10.1/24 dev dum1
