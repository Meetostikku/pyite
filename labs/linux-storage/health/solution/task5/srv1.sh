# the lab's two disks and their loop devices, then iostat's one-second report (-y: skip the since-boot one);
# the lab disk whose loop device reads the most is the busy one
disks=$(pyite-disks list)
loops=$(echo "$disks" | awk '{print $2}' | xargs)
busy=$(iostat -dxy 1 1 | awk -v l="$loops" 'BEGIN { n = split(l, a, " "); for (i = 1; i <= n; i++) mine[a[i]] = 1 }
  ($1 in mine) && $3 + 0 >= m { m = $3 + 0; d = $1 } END { print d }')
mkdir -p /root/answers
echo "$busy $(echo "$disks" | awk -v d="$busy" '$2 == d {print $1}')" > /root/answers/busy
