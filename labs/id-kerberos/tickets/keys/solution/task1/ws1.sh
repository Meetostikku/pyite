su - alice -c 'echo Alice-2026 | kinit alice' >/dev/null
su - alice -c 'kvno host/srv1.harbor.test' >/dev/null
# a spare ticket from before the key change, in a cache of its own
echo Alice-2026 | KRB5CCNAME=FILE:/tmp/old-cc kinit alice >/dev/null
KRB5CCNAME=FILE:/tmp/old-cc kvno host/srv1.harbor.test >/dev/null
