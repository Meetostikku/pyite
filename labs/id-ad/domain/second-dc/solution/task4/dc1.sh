systemctl start samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
for nc in DC=ad,DC=harbor,DC=test CN=Configuration,DC=ad,DC=harbor,DC=test; do
  samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test $nc -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
  samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test $nc -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
done
for i in $(seq 60); do samba-tool drs showrepl --summary 2>/dev/null | grep -q "ALL GOOD" && break; sleep 3; done
