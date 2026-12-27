# Task 3: the failed rules of high severity
xmllint --xpath "//*[local-name()='rule-result'][@severity='high'][*[local-name()='result']='fail']/@idref" /srv/scans/stig-1.xml | grep -o 'content_rule_[a-z0-9_-]*' | sed 's/content_rule_//' > /root/answers/high
