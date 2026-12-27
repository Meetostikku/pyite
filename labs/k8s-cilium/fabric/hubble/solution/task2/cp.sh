#!/usr/bin/env bash
# Task 2: the filter, as hubble observe flags: from namespace lab, to the web pods, dropped only.
echo '--from-namespace lab --to-label app=web --verdict DROPPED' >/root/filter.txt
