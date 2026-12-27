samba-tool drs options dc1.ad.harbor.test --dsa-option=-DISABLE_OUTBOUND_REPL -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test DC=ad,DC=harbor,DC=test -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
