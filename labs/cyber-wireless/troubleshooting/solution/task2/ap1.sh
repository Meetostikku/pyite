#!/bin/sh
# Ticket 2: radius drops every request from ap1 ("invalid Message-Authenticator ... Shared secret is
# incorrect"): CHG-3101 rotated the secret in radius's clients.conf, and ap1 still uses the old one.
# radius stays as the identity team left it, so ap1 gets the secret radius has for it.
s=office-radius-2026
sed -i "s/^auth_server_shared_secret=.*/auth_server_shared_secret=$s/" /etc/hostapd/ap1.conf
pkill -x hostapd; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd /etc/hostapd/ap1.conf >> /var/log/hostapd.log 2>&1 </dev/null &
sleep 3
