# srv1: an AlmaLinux 9.9 server, a real virtual machine with SELinux enforcing (pyite-vm init runs this in the
# guest as root once it is up). The orders application logs through syslog (facility local0); the team wanted its
# lines in their own file, /var/log/app/app.log, so someone made the folder in /root and moved it into place.
set -eu
install -d -o learner -g learner /home/learner/answers

# the application: one log line per order (a stand-in for the real program)
cat > /usr/local/bin/orders-app <<'APP'
#!/bin/sh
# orders-app: record one order in the log (syslog facility local0)
logger -p local0.info -t orders-app "order ${1:-1001} received"
APP
chmod 755 /usr/local/bin/orders-app

# rsyslog: local0 into its own file
printf '# the orders application (orders-app) logs to local0\nlocal0.*    /var/log/app/app.log\n' > /etc/rsyslog.d/app.conf

# the folder, made where the admin happened to be (root's home) and then moved: mv keeps its label
mkdir -p /root/app-logs
mv /root/app-logs /var/log/app
systemctl restart rsyslog
/usr/local/bin/orders-app 1001
