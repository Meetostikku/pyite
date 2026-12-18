# the profile the complain-mode runs taught: the script, its settings, the programs it runs, its data and its report
cat > /etc/apparmor.d/usr.local.bin.sales-report <<'EOP'
# AppArmor profile for the nightly sales report (/usr/local/bin/sales-report)
abi <abi/4.0>,
include <tunables/global>

profile sales-report /usr/local/bin/sales-report {
  include <abstractions/base>

  /usr/local/bin/sales-report r,
  /etc/sales-report.conf r,
  /usr/bin/cat ix,
  /usr/bin/mawk ix,
  /usr/bin/sort ix,
  /usr/bin/wc ix,
  /srv/data/ r,
  /srv/data/*.csv r,
  /srv/reports/daily.txt rw,
}
EOP
aa-complain /etc/apparmor.d/usr.local.bin.sales-report >/dev/null
. /run/pyite-apparmor.env
aa-exec -n "$AA_NS" -p sales-report -- /usr/local/bin/sales-report
