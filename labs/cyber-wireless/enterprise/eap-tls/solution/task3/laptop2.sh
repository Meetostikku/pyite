#!/bin/sh
# Task 3: nudge the lost laptop to re-authenticate so the server rejects its revoked certificate.
wpa_cli -i wlan0 reassociate 2>/dev/null || true
