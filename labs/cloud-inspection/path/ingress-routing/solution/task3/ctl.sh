#!/bin/bash
# Task 3: the way back through the same appliance. rt-web's default route (in web.tf) now targets fw1's
# interface instead of the internet gateway, so web1's answers to the Internet pass fw1 too.
sed -i 's|gateway_id = aws_internet_gateway\.web\.id|network_interface_id = aws_network_interface.fw1_web.id|' /root/cloud/web.tf
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
