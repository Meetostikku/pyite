#!/bin/sh
# Ticket 4: CHG-2431 gave vpc-app a second range, 10.21.0.0/16, and the VPC's attachment propagates it into tgw-rt,
# so the VPN announces it at once. The Direct Connect gateway's association still allows only 10.20.0.0/16, and over
# a transit VIF the cloud announces only the allowed prefixes: the circuits never carried the new range, and
# onprem1 sent to it by its tunnels. Add the range to the allowed prefixes; hub applies the list within seconds.
dx-gateway allow 10.21.0.0/16
