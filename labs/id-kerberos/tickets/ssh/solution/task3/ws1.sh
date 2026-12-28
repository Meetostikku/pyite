su - alice -c 'mkdir -p ~/.ssh; printf "Host *.harbor.test\n    GSSAPIAuthentication yes\n" > ~/.ssh/config; chmod 600 ~/.ssh/config'
su - alice -c 'echo Alice-2026 | kinit alice' >/dev/null
su - alice -c 'ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new srv1.harbor.test id' >/dev/null 2>&1
