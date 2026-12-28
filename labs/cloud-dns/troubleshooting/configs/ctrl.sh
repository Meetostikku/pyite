# ctrl: the provider's control network (10.250.0.0/24), a plain Linux bridge. It joins your OpenTofu controller
# (ctl) to the cloud's API (api), the API to the cloud routers it programs (vra, vrb, hub, the resolvers rsa and rsb,
# svc), and the resolvers to pubdns, the stand-in for the Internet's DNS (a real resolver reaches it through the provider's own network, not
# through your VPC). No VM and no customer router is on it, as no customer reaches a cloud's control plane.
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 eth9; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up
