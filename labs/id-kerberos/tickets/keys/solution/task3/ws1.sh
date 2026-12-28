su - alice -c 'kdestroy; echo Alice-2026 | kinit alice' >/dev/null
su - alice -c 'kvno host/srv1.harbor.test' >/dev/null
su - alice -c 'ssh -n -o BatchMode=yes srv1.harbor.test id' >/dev/null 2>&1
true
