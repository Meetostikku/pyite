#!/bin/sh
# Serials 1 and 2: the learner's terminals (the page gives each terminal panel one of them). Each opens a shell on
# the node named in /run/pyite-term.<N> ("<node> <shell|cli>"); the page changes it with term_to (lib.sh),
# which kills the shell, and this loop opens the next one.
export PATH=/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin TERM=xterm-256color
t=$(tty); t=${t#/dev/ttyS}
trap '' HUP   # a shell ending (or killed by term_to) must not take this loop with it
stty sane 2>/dev/null
while :; do
  set -- $(cat "/run/pyite-term.$t" 2>/dev/null)
  n=$1 mode=$2
  if [ -z "$n" ] || [ ! -d "/var/lib/pyite/nodes/$n" ]; then sleep 0.3; continue; fi
  kind=$(cat "/var/lib/pyite/nodes/$n/kind")
  if [ "$kind" = frr ] && [ "$mode" != shell ]; then sh_=vtysh; elif [ "$kind" = frr ]; then sh_="sh -l"; else sh_="bash -l"; fi
  sh -c 'echo $$ > "/run/pyite-term.$1.pid"; shift; exec nx "$@"' _ "$t" "$n" $sh_
  rm -f "/run/pyite-term.$t.pid"
  # the shell ended by itself (exit): wait until the page points this terminal somewhere again
  [ "$(cat "/run/pyite-term.$t" 2>/dev/null)" = "$n $mode" ] && rm -f "/run/pyite-term.$t"
done
