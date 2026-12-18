# Task 2: the colleague's quick fix, the next scan, and what changed
/usr/local/sbin/backup-quick-fix
systemctl start baseline-scan.service
cp /srv/scans/previous.xml /srv/scans/drift-before.xml
cp /srv/scans/latest.xml /srv/scans/drift-after.xml
fails() { xmllint --xpath "//*[local-name()='rule-result'][*[local-name()='result']='fail']/@idref" "$1" | grep -o 'content_rule_[a-z0-9_-]*' | sed 's/content_rule_//' | sort -u; }
comm -13 <(fails /srv/scans/previous.xml) <(fails /srv/scans/latest.xml) > /srv/scans/drift.txt
