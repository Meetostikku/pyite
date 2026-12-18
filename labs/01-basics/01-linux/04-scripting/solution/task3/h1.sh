mkdir -p /root/answers
cat > /root/answers/sweep.sh <<'SCRIPT'
#!/bin/bash
# sweep.sh: ping each address given as an argument once and say whether it answered
for ip in "$@"; do
  if ping -c1 -W1 "$ip" >/dev/null; then
    echo "$ip up"
  else
    echo "$ip down"
  fi
done
SCRIPT
chmod +x /root/answers/sweep.sh
