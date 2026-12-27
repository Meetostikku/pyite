#!/bin/sh
# Turn on client isolation on the guest AP (ap2) so associated guest devices cannot reach each other,
# then reload the guest AP.
grep -q '^ap_isolate=1' /etc/hostapd-guest.conf || echo 'ap_isolate=1' >> /etc/hostapd-guest.conf
pkill -f hostapd-guest.conf 2>/dev/null; sleep 1
hostapd -B /etc/hostapd-guest.conf
