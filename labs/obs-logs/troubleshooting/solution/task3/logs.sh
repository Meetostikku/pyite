# Task 3: the alert's selector asked for kind="sessions"; Promtail's label value is "session". The ruler reads
# the file again within 10 s.
sed -i 's/{kind="sessions"}/{kind="session"}/' /etc/loki/rules/fake/bgp.yaml
