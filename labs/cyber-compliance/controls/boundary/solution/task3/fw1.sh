# Task 3: load the rules at every boot, and save the evidence: the rule set with its counters.
systemctl enable nftables >/dev/null 2>&1
{
  echo "SC-7 evidence for fw1, collected $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo; echo "== examine: the flows the plan allows (/etc/ssp/flows.txt)"; cat /etc/ssp/flows.txt
  echo; echo "== examine: loaded at boot"; systemctl is-enabled nftables
  echo; echo "== examine and test: the running rule set, with counters after the outside test"; nft list ruleset
} > /root/evidence/SC-7.txt
