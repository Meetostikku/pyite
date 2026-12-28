for g in staff ops helpdesk contractors; do samba-tool group show $g >/dev/null 2>&1 || samba-tool group add $g --groupou=OU=Staff >/dev/null; done
for u in alice:Alice bob:Bob carol:Carol dave:Dave; do
  n=${u%%:*}; g=${u#*:}
  samba-tool user show $n >/dev/null 2>&1 || samba-tool user create $n $g-2026 --userou=OU=Staff --given-name=$g --surname=Harbor >/dev/null
done
for p in staff:alice staff:bob staff:carol ops:bob helpdesk:carol contractors:dave; do
  samba-tool group listmembers ${p%%:*} | grep -qx ${p#*:} || samba-tool group addmembers ${p%%:*} ${p#*:} >/dev/null
done
