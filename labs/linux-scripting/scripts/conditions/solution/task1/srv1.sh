mkdir -p /root/answers
nothing=
[ -n $nothing ]; a=$?
[ -n "$nothing" ]; b=$?
[ $nothing = "" ] 2>/dev/null; c=$?
[ "$nothing" = "" ]; d=$?
echo "$a $b $c $d" > /root/answers/empty-tests
