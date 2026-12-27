# warn at 80% full, and make the comment say what the test really does (at least, not more than)
cd /root/adminscripts
sed -i 's/^limit=90$/limit=80/' disk-report
sed -i 's/^# disk-report: list file systems that are fuller than the limit$/# disk-report: list file systems that are at least limit percent full/' disk-report
git add disk-report
git diff --cached --quiet || git commit -q -m "disk-report: warn at 80% full"
