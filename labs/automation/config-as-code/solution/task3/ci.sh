#!/usr/bin/env bash
set -e
jq '.description = "prod-loopback-v2"' /opt/netops/intent/r1-lo0.json > /tmp/r1-lo0.json
mv /tmp/r1-lo0.json /opt/netops/intent/r1-lo0.json
/opt/netops/deploy.sh
