samba-tool ou list | grep -qx OU=Admins || samba-tool ou add OU=Admins >/dev/null
samba-tool user show alice-adm >/dev/null 2>&1 ||
  samba-tool user create alice-adm 'Alice-Admin-2026-Harbor' --userou=OU=Admins --given-name=Alice --surname='Harbor (admin)' >/dev/null
samba-tool group listmembers "Domain Admins" | grep -qx alice-adm || samba-tool group addmembers "Domain Admins" alice-adm >/dev/null
