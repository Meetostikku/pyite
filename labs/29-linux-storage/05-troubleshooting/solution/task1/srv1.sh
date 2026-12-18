# the mount from boot may still be retrying: wait for it to give up, then mount again
for i in $(seq 1 20); do systemctl start mnt-projects.mount && break; sleep 10; done
