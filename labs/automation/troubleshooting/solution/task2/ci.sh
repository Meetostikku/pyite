#!/usr/bin/env bash
# Ticket 2: deploy.sh pushed the intent with update, which merges into what is there, so the retired
# address stayed on lo0. Replace the subtree with the intent, then run the deploy.
set -e
sed -i 's/set --update-path \/interface\[name=lo0\] --update-file/set --replace-path \/interface[name=lo0] --replace-file/' /opt/netops/deploy.sh
/opt/netops/deploy.sh
