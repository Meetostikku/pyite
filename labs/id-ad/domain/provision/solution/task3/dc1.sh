mkdir -p /root/answers
samba-tool domain level show | sed -n 's/^Forest function level: *//p' > /root/answers/forest-level
samba-tool dbcheck 2>&1 | sed -n 's/.*(\([0-9]*\) errors).*/\1/p' > /root/answers/dbcheck-errors
