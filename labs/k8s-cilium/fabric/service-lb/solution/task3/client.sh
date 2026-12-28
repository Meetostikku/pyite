#!/usr/bin/env bash
# Task 3: nothing to configure - the NodePort exists since Task 1. Ask for the page through w1.
curl -s -m 3 http://192.168.1.11:30080/ >/dev/null || true
