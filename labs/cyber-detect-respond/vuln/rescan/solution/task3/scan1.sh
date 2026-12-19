# Task 3: one exception: a finding the mirror has no tested fix for yet, with its compensating control
adv=$(oval-findings /srv/scans/srv2-2.xml | awk -F'\t' '{print $2}' | sort -u | head -1)
review=$(date -d '+30 days' +%F)
{ echo advisory,host,reason,compensating_control,owner,review_by
  echo "$adv,srv2,no tested update on the site mirror yet,srv2 takes no connections from outside the server LAN; its sudo and SSH logins are watched daily until it is patched,build team lead,$review"
} > /srv/scans/exceptions.csv
