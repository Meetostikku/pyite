su - alice -c 'echo Alice-2026 | kinit alice' >/dev/null
su - alice -c 'curl -s --negotiate -u : http://web1.harbor.test/intranet/' >/dev/null
