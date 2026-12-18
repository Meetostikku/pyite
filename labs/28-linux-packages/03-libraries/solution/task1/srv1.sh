ldd /opt/acme/bin/acme-query | awk '/not found/ {print $1}' > /root/answers/missing
