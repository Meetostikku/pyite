#!/bin/sh
# Serials 1 and 2: the learner's terminals (the page gives each terminal panel one of them). Each opens a shell on
# the node named in /run/pyite-term.<N> ("<node> <shell|cli>"); the page changes it with term_to (lib.sh),
# which kills the shell, and this loop opens the next one.
export PATH=/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin TERM=xterm-256color
t=$(tty); t=${t#/dev/ttyS}
trap '' HUP   # a shell ending (or killed by term_to) must not take this loop with it
stty sane 2>/dev/null
f=/run/pyite-term.$t
while :; do
  line=; [ -f "$f" ] && read -r line < "$f"
  set -- $line
  n=$1 mode=$2
  if [ -z "$n" ]; then
    # nothing to show: sleep until term_to points this terminal somewhere, which kills the pid in $f.pid. No
    # polling: a loop that wakes every few tenths of a second keeps the emulator busy while the lab idles (#2891).
    # The pid is written before the second look, so a term_to between the two looks is seen or kills the sleep.
    sleep 86400 & s=$!
    echo "$s" > "$f.pid"
    line=; [ -f "$f" ] && read -r line < "$f"
    [ -n "$line" ] && kill "$s" 2>/dev/null
    wait "$s" 2>/dev/null; rm -f "$f.pid"; continue
  fi
  if [ ! -d "/var/lib/pyite/nodes/$n" ]; then sleep 1; continue; fi
  kind=$(cat "/var/lib/pyite/nodes/$n/kind")
  if [ "$kind" = frr ] && [ "$mode" != shell ]; then sh_=vtysh; elif [ "$kind" = frr ]; then sh_="sh -l"; else sh_="bash -l"; fi
  # pid first, then look again (#2886): term_to writes the file before it reads the pid, so a term_to that came
  # after the read above either kills this shell or is seen here, and the terminal never opens the node before
  sh -c 'echo $$ > "/run/pyite-term.$1.pid"; [ "$(cat "/run/pyite-term.$1" 2>/dev/null)" = "$2 $3" ] || exit 0
    n=$2; shift 3; exec nx "$n" "$@"' _ "$t" "$n" "$mode" $sh_
  rm -f "/run/pyite-term.$t.pid"
  # the shell ended by itself (exit): wait until the page points this terminal somewhere again
  [ "$(cat "/run/pyite-term.$t" 2>/dev/null)" = "$n $mode" ] && rm -f "/run/pyite-term.$t"
done
