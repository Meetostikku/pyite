#!/usr/bin/env bash
# Ticket 1: the drift report read lo0 from the state datastore, which holds every read-only leaf
# (oper-state, counters, ...) next to the configuration, so it never matched the intent file. Compare
# configuration with configuration.
set -e
sed -i 's/--type state --path \/interface\[name=lo0\] /--type config --path \/interface[name=lo0] /' /opt/netops/diff.sh
/opt/netops/diff.sh || true
