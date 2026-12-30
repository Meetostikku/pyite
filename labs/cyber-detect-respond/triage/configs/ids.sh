# ids: the intrusion detection system (IDS). eth1 receives fw1's copy of the DMZ link (no address: it only
# listens); eth2 is its address on the SOC LAN. Suricata runs with the site's two local rules and writes its
# alerts, one JSON object a line, to /var/log/suricata/eve.json. Its clock is in UTC.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 mtu 1500; ip link set eth2 mtu 1500
ip link set eth1 up promisc on
ip addr add 192.168.40.20/24 dev eth2 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.40.1
mkdir -p /etc/suricata/rules /var/log/suricata /var/spool/rsyslog /etc/rsyslog.d
cat > /etc/rsyslog.d/00-capabilities.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
CONF

# A small configuration of our own: the DMZ is home, alerts only in eve.json, one capture thread.
cat > /etc/suricata/pyite.yaml <<'YML'
%YAML 1.1
---
vars:
  address-groups:
    HOME_NET: "[192.168.20.0/24]"
    EXTERNAL_NET: "!$HOME_NET"
  port-groups:
    SSH_PORTS: "22"
default-log-dir: /var/log/suricata/
outputs:
  - eve-log:
      enabled: yes
      filetype: regular
      filename: eve.json
      types:
        - alert
af-packet:
  - interface: eth1
    cluster-id: 99
    cluster-type: cluster_flow
default-rule-path: /etc/suricata/rules
rule-files:
  - local.rules
classification-file: /etc/suricata/classification.config
reference-config-file: /etc/suricata/reference.config
YML

# The site's rule, sid 1000101: five or more new SSH connections from one address within 60 seconds, the
# pattern of password guessing. One alert per address per 60 seconds (threshold type both).
cat > /etc/suricata/rules/local.rules <<'RULES'
alert tcp any any -> $HOME_NET 22 (msg:"PYITE SSH connection burst from one source"; flags:S,12; threshold: type both, track by_src, count 5, seconds 60; classtype:attempted-recon; sid:1000101; rev:1;)
RULES

pkill -x Suricata-Main 2>/dev/null
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid
suricata -c /etc/suricata/pyite.yaml --af-packet=eth1 --runmode=single -D >/dev/null 2>&1
true
