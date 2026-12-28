# Task 3: only the staff group: the route's policy checks the groups claim, and Pomerium starts again with it
sed -i 's/- authenticated_user: true/- claim\/groups: staff/' /etc/pomerium/config.yaml
grep -q 'claim/groups: staff' /etc/pomerium/config.yaml
systemctl stop pomerium 2>/dev/null; systemctl reset-failed pomerium 2>/dev/null
systemd-run --unit=pomerium -p EnvironmentFile=/etc/pomerium/secrets.env pomerium --config /etc/pomerium/config.yaml
for i in $(seq 60); do (exec 3<>/dev/tcp/127.0.0.1/443) 2>/dev/null && break; sleep 1; done
