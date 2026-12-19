# Task 1: every finding of both servers, one line per CVE, and the ones whose CVE is on the KEV list
oval-findings /srv/scans/srv1-1.xml /srv/scans/srv2-1.xml > /root/findings.tsv
jq -r '.vulnerabilities[].cveID' /opt/pyite/vulndata/known_exploited_vulnerabilities.json > /root/kev-cves.txt
awk -F'\t' 'NR==FNR {kev[$1]=1; next} $4 in kev' /root/kev-cves.txt /root/findings.tsv > /root/answers/kev.tsv
