"""cloudsync: the reconciler of PYITE's Cloud networking labs.

moto (a mock of the AWS API) stores what a learner's OpenTofu code asks for and moves no packets. cloudsync reads
moto's objects through ordinary boto3 Describe calls, works out what each lab node must hold for them, and serves
that as one desired-state document per node. A small agent on each node (pyite-cloudsync-agent) fetches its
document, runs the commands of every item that is new or changed, undoes every item that went away, and logs each
command to /var/log/cloudsync.log. That is how a cloud's control plane programs the hosts under it, in miniature.

One module per construct, each a pure function from a snapshot of moto's objects and the lab's map to Items:
  vpc.py     subnets with no layer 2: .1 on every VM port, a /32 per VM, proxy ARP, the source/destination check
  routes.py  route tables and their associations: an ip route table per route table, an ip rule per VM port
  sg.py      security groups: one nftables chain per group, members as sets
  edge.py    internet gateway (elastic IPs as one-to-one NAT) and NAT gateways (source NAT)
  tgw.py     transit gateways: a VRF per route table, attachments, associations, propagations, static routes
  vpn.py     site-to-site VPN connections on a transit gateway: two IPsec tunnels and BGP on the cloud's endpoints
"""
__version__ = "0.1.0"
