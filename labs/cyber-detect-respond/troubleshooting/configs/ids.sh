# ids: the intrusion detection system (IDS). eth1 receives fw1's copy of the DMZ link (no address: it only
# listens); eth2 is its address on the security team's LAN. Suricata runs the site's rule and writes its
# alerts, one JSON object a line, to /var/log/suricata/eve.json; rsyslog ships that file to siem. Like fw1 and
# srv1, it keeps the site's local time (America/Chicago).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ln -sf /usr/share/zoneinfo/America/Chicago /etc/localtime
echo America/Chicago > /etc/timezone
ip link set eth1 mtu 1500; ip link set eth2 mtu 1500
ip link set eth1 up promisc on
ip addr add 192.168.40.20/24 dev eth2 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.40.1
mkdir -p /etc/suricata/rules /var/log/suricata /var/spool/rsyslog /etc/rsyslog.d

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
# The site's rule, sid 1000101: five or more new SSH connections from one address within 60 seconds.
cat > /etc/suricata/rules/local.rules <<'RULES'
alert tcp any any -> $HOME_NET 22 (msg:"PYITE SSH connection burst from one source"; flags:S,12; threshold: type both, track by_src, count 5, seconds 60; classtype:attempted-recon; sid:1000101; rev:1;)
RULES
touch /var/log/suricata/eve.json
if ! pgrep -x Suricata-Main >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -c /etc/suricata/pyite.yaml --af-packet=eth1 --runmode=single -D >/dev/null 2>&1
fi

cat > /etc/rsyslog.d/forward.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/suricata/eve.json" Tag="suricata" Facility="local5" Severity="warning"
      ruleset="to-siem")
ruleset(name="to-siem") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
CONF
pgrep -x rsyslogd >/dev/null || { rm -f /var/run/rsyslogd.pid; rsyslogd; }
true
