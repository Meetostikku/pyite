# Task 3 (scan1): the scanner's SSH alias for app1 pointed at 192.168.30.12, app2's address, so every scan of
# "app1" read app2. Point it at app1 (192.168.30.11) and scan again.
sed -i '/^Host app1$/,/^Host /s/^  HostName .*/  HostName 192.168.30.11/' /root/.ssh/config
systemctl start vuln-scan.service
