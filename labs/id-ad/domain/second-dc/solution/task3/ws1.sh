mkdir -p /root/answers
export KRB5CCNAME=FILE:/tmp/t3-alice
# with dc1 down one kinit takes about 20 s; on a busy host one can get no answer at all. Try again while
# under 60 s have passed, inside labctl's 120 s per script, and show the last trace if none got an answer (#1789)
SECONDS=0; kdc=; i=0
while [ -z "$kdc" ] && [ "$SECONDS" -lt 60 ]; do
  i=$((i+1))
  rm -f /tmp/t3-trace; echo Alice-2026 | KRB5_TRACE=/tmp/t3-trace timeout 50 kinit alice >/dev/null 2>&1
  kdc=$(grep -o 'Received answer ([0-9]* bytes) from [a-z]* [0-9.]*' /tmp/t3-trace | tail -1 | awk '{print $NF}')
  [ -n "$kdc" ] || { echo "kinit try $i (${SECONDS}s): no KDC answered"; sleep 2; }
done
[ -n "$kdc" ] || { echo "no KDC answered alice's kinit; the last trace:"; cat /tmp/t3-trace; exit 1; }
cp /tmp/t3-trace /root/answers/kdc-trace
