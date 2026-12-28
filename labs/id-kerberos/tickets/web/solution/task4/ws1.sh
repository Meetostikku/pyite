# a forwardable TGT, forwarded to srv1 with ssh -K, used there for the intranet
su - alice -c 'echo Alice-2026 | kinit -f alice' >/dev/null
su - alice -c "ssh -n -K -o BatchMode=yes -o StrictHostKeyChecking=accept-new srv1.harbor.test 'curl -s --negotiate -u : http://web1.harbor.test/intranet/'" >/dev/null 2>&1
true
