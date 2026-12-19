# Task 2: before and after, per server: the counts, and the advisories the patch fixed
cd /srv/scans
for h in srv1 srv2; do
  oval-findings $h-1.xml | cut -f2 | sort -u > $h-1.true
  oval-findings $h-2.xml | cut -f2 | sort -u > $h-2.true
done
{ for h in srv1 srv2; do echo "$h before $(wc -l < $h-1.true) after $(wc -l < $h-2.true)"; done
  for h in srv1 srv2; do comm -23 $h-1.true $h-2.true | sed "s/^/fixed $h /"; done
} > /srv/scans/rescan-report.txt
