# Task 2: the base score of git's CVE-2025-48384, from its vector (worked by hand in the workbook)
v=$(awk -F'\t' '$4=="CVE-2025-48384" {print $5; exit}' /root/findings.tsv)
cvss_calculator -n -v "$v" | awk '/^Base Score/ {print $3}' > /root/answers/git-score
