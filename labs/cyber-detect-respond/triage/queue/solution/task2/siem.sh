# Task 2 (siem): silence the two alerts that need no action, each with a reason and matchers that name
# exactly one alert. Silences with the same matchers from an earlier run are expired first.
am="amtool --alertmanager.url=http://127.0.0.1:9093"
silence() {   # silence COMMENT MATCHER...
  c=$1; shift
  $am silence query -q "$@" | xargs -r $am silence expire
  $am silence add --author=analyst1 --duration=24h --comment="$c" "$@"
}
silence "SOC-1 false positive: mon1's SSH check uses the monitor password changed in November; ticket to fix the check" \
  alertname=SSHBruteForce src_ip=192.168.40.30
silence "SOC-1 benign: 203.0.113.50 is a research scanner surveying the internet; srv1 shows it only SSH and HTTP" \
  alertname=FirewallPortScan src_ip=203.0.113.50
$am silence query
