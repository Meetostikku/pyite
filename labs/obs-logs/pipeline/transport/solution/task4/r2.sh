# Task 4: 1,000 numbered lines over the TLS hop. When the solutions run back to back, Task 3's outage and the
# relay's restart take about 65 seconds, so wait that out first (in the workbook you send them by hand).
( sleep 75; seqsend tls-test 1000 ) >/dev/null 2>&1 &
