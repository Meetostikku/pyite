# Ticket 3: the loop runs in the script's own shell, so the count it keeps is still there for the last echo.
cat > /usr/local/bin/quota-report <<'EOT'
#!/bin/bash
# quota-report: lists the home folders over the office limit of 2 MiB, then how many there are.
limit_kb=2048
count=0
while read -r kb dir; do
  if [ "$kb" -gt "$limit_kb" ]; then
    echo "over: $dir ($kb KiB)"
    count=$((count + 1))
  fi
done < <(du -sk /home/*)
echo "$count users over quota"
EOT
