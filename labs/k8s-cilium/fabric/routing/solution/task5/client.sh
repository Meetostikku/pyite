#!/usr/bin/env bash
# Task 5: wait for the fabric to carry 198.51.100.10 (the leaves' route maps were just changed).
for _ in $(seq 1 30); do curl -s -m 2 http://198.51.100.10/ >/dev/null && break; sleep 2; done
