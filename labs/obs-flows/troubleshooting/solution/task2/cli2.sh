# Task 2: a flow of exactly 20,000 packets across eth4, sent once nfacctd has restarted with renormalize and has
# edge's templates and sampling options again. This file runs before collector's and edge's (node order), so the
# flow goes in the background, 45 s on: records of it that reach the old nfacctd aren't scaled up (#1671).
setsid sh -c 'sleep 45; flowgen 198.51.100.1 20000 200 9300 2000 > /tmp/flowgen-9300.txt 2>&1' \
  >/dev/null 2>&1 < /dev/null &
true
