# bulk gets a class too, so it leaves a dead or lossy Internet tunnel: loose limits, the Internet preferred
grep -q "^class bulk " /etc/sla-steer.conf || echo "class bulk 200 wgi wgm 1000 50" >> /etc/sla-steer.conf
