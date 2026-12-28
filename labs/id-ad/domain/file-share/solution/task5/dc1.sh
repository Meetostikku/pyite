# RFC 2307 numbers in the directory (the domain was provisioned with --use-rfc2307): one per group, one per user
for g in "Domain Users:10000" staff:10001 ops:10002 helpdesk:10003 contractors:10004; do
  n=${g%:*}; id=${g##*:}
  samba-tool group show "$n" --attributes=gidNumber 2>/dev/null | grep -q '^gidNumber:' || samba-tool group addunixattrs "$n" "$id" >/dev/null
done
for u in alice:10101 bob:10102 carol:10103 dave:10104 erin:10105 grace:10106; do
  n=${u%:*}; id=${u##*:}
  samba-tool user show "$n" --attributes=uidNumber 2>/dev/null | grep -q '^uidNumber:' || samba-tool user addunixattrs "$n" "$id" --gid-number=10000 >/dev/null
done
