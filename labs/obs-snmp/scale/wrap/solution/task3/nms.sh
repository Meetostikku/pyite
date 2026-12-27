# Task 3: skip the interval when sysUpTime went backwards (the agent restarted); safe to run twice
grep -q 'went backwards' /usr/local/bin/poll-rate || \
  sed -i '/^  read_counter; t2=\$t c2=\$c$/a\  [ "$t2" -lt "$t1" ] \&\& { echo "$(date +%T) $name agent restarted (sysUpTime went backwards): no rate"; t1=$t2 c1=$c2; continue; }' /usr/local/bin/poll-rate
