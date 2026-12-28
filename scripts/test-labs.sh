#!/usr/bin/env bash
# For each lab: deploy, expect EVERY check to FAIL, apply the solution, expect all to PASS.
# Usage (inside the VM): sudo scripts/test-labs.sh [--prefix] [--live] [lab-id | series | NN-module ...]
# Ids match exactly; --prefix also takes every lab whose id starts with an argument.
# Details and output format: scripts/test-labs.py.
exec python3 "$(dirname "$0")/test-labs.py" "$@"
