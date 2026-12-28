#!/bin/bash
# Task 2: peer the two transit gateways. The request from tgw (us-east-1), the accept in us-west-2, the peering
# attachment associated with a route table on each side, and a static route each way: peering propagates nothing.
cat > /root/cloud/peering.tf <<'TF'
resource "aws_ec2_transit_gateway_peering_attachment" "east_west" {
  transit_gateway_id      = aws_ec2_transit_gateway.tgw.id
  peer_region             = "us-west-2"
  peer_transit_gateway_id = aws_ec2_transit_gateway.west.id
  tags                    = { Name = "tgw-east-west" }
}

# the owner of the peer transit gateway accepts, in its own Region
resource "aws_ec2_transit_gateway_peering_attachment_accepter" "east_west" {
  provider                      = aws.west
  transit_gateway_attachment_id = aws_ec2_transit_gateway_peering_attachment.east_west.id
  tags                          = { Name = "tgw-east-west" }
}

# what arrives over the peering is looked up in tgw-rt (east) and tgw-west-rt (west)
resource "aws_ec2_transit_gateway_route_table_association" "peering_east" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.east_west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
  depends_on                     = [aws_ec2_transit_gateway_peering_attachment_accepter.east_west]
}

resource "aws_ec2_transit_gateway_route_table_association" "peering_west" {
  provider                       = aws.west
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment_accepter.east_west.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}

# prod (associated with rt-spokes) to vpc-west: more specific than rt-spokes' 10.0.0.0/8 blackhole
resource "aws_ec2_transit_gateway_route" "spokes_to_west" {
  destination_cidr_block         = "10.5.0.0/16"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.east_west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
  depends_on                     = [aws_ec2_transit_gateway_peering_attachment_accepter.east_west]
}

# vpc-west to prod only
resource "aws_ec2_transit_gateway_route" "west_to_prod" {
  provider                       = aws.west
  destination_cidr_block         = "10.1.0.0/16"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment_accepter.east_west.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
