# Task 3: score every finding, keep each advisory's deciding CVE, and rank: KEV first, then exposure, then score
while IFS=$'\t' read -r host adv sev cve vec; do
  score=-; [ "$vec" != - ] && score=$(cvss_calculator -n -v "$vec" | awk '/^Base Score/ {print $3}')
  kev=no; grep -qx "$cve" /root/kev-cves.txt && kev=yes
  exposure=internal; [ "$host" = srv1 ] && exposure=internet
  echo "$host,$adv,$cve,$kev,$exposure,$score,$vec"
done < /root/findings.tsv > /root/scored.csv
{ echo host,advisory,cve,kev,exposure,score,vector
  sort -t, -k4,4r -k6,6gr /root/scored.csv | awk -F, '!seen[$1","$2]++' | sort -t, -k4,4r -k5,5r -k6,6gr
} > /root/ranking.csv
