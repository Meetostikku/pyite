systemctl set-property report.service CPUQuota=20%
# one run under the limit: 20 seconds, at a fifth of one processor
systemctl start report.service
