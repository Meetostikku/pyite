# moto patches

Small fixes to moto 5.2.7 that the Cloud networking labs need. images/auto/Dockerfile applies every `*.patch` here
to the installed wheel with `git apply`, which fails the build if moto changed under them, and
images/auto/offline-check.sh tests each one. Recheck them all on every moto bump.

Policy (user, Dec 23 and Dec 24): a moto bug that blocks a lab gets a patch here. Each one gets a Gitea issue, a test in
offline-check.sh or the cloudsync tests, documentation ranges (RFC 5737, RFC 3849) for any address it makes up,
and a line below. A feature moto lacks is worked around in the lab and explained in its workbook instead.

| Patch | Gitea | What upstream moto 5.2.7 does |
|---|---|---|
| 20-vpn-tunnel-options | #1853 | drops a VPN connection's tunnel options: no Options.TunnelOptions, one fixed customer gateway configuration for both tunnels (one outside address, 169.254.44.41/42, one key), no ModifyVpnTunnelOptions |
| 01-tgw-static-route-attachments | #1518 | returns a transit gateway static route with an empty TransitGatewayAttachments list |
| 02-route53-private-zone-from-vpc | #1518 | makes a public zone from CreateHostedZone with a VPC unless HostedZoneConfig.PrivateZone is set |
| 03-subnet-ipv6-association-filters | #1576 | lacks the subnet ipv6-cidr-block-association.* filters and nests the association state, so the AWS provider waits forever |
| 04-ipv6-blocks-in-order | #1581 | gives each VPC's Amazon-provided IPv6 /56 at random from its own 2400:6500::/32 prefix (moto's choice, kept: the patch only fixes the order) |
| 05-elbv2-arn-path-by-type | #1584 | gives every load balancer ARN the app/ path, so a gateway load balancer's listener gets a protocol moto then refuses |
| 06-traffic-mirror-filter-rules | #1585 | has no traffic mirror filter rules and can't delete traffic mirror filters or targets |
| 07-resolver-rule-associations-unnamed | #1583 | answers ListResolverRuleAssociations with HTTP 500 when an association has no name |
| 08-interface-endpoint-address-in-subnet | #1591 | gives an interface endpoint's network interfaces random 10.x addresses, mostly outside their subnets |
| 09-replace-route-vpc-endpoint | #1628 | ignores VpcEndpointId in ReplaceRoute, leaving the route with no target |
| 10-eip-documentation-range | #1672 | gives an elastic IP allocated without an address (and so its NAT gateway) a random 127.x loopback address |
| 11-nacl-entry-icmp | #1685 | drops a network ACL entry's ICMP type and code (it reads Icmp.Code, its parser gives IcmpTypeCode.Code), so every ICMP rule plans a change |
| 12-tgw-vpc-attachment-tags | #1686 | gives a transit gateway VPC attachment the tags of the "transit-gateway-route-table" tag specification, so one created with tags has none |
| 16-resolver-query-log-config-delete | #1848 | can create and associate a Resolver query logging configuration but has no DisassociateResolverQueryLogConfig or DeleteResolverQueryLogConfig, so OpenTofu can't destroy either, and ListTagsForResource refuses a query log config's ARN, so OpenTofu can't create one |
