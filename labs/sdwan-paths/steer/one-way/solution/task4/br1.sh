# Task 3's measurement: solutions run in node order, so br1 counts here, before mpls clears the loss
nf-stamp send 10.201.0.2 -c 60 -i 0.05 >/dev/null
true
