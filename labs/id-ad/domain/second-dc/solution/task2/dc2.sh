samba-tool user show erin >/dev/null 2>&1 || samba-tool user create erin Erin-2026 --userou=OU=Staff --given-name=Erin --surname=Harbor >/dev/null
samba-tool group listmembers staff | grep -qx erin || samba-tool group addmembers staff erin >/dev/null
samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test DC=ad,DC=harbor,DC=test -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
