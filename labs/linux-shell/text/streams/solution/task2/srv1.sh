# Append only stdout, unless this run's lines are already the last three (safe to run twice).
l=/var/log/nightly/nightly.log
[ "$(tail -n 3 $l)" = "$(/usr/local/bin/nightly 2>/dev/null)" ] && [ "$(wc -l < $l)" -gt 6 ] || /usr/local/bin/nightly 2>/dev/null | tee -a $l
true
