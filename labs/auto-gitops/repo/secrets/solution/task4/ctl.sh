# Task 4: a local hook that refuses a password in clear, on a branch no-secrets
cd /root/routers
git switch -q -C no-secrets main
cat > tools/no-secrets <<'SH'
#!/bin/sh
# no-secrets: refuse a commit that writes a password in clear. A password line must name a secret the routers
# keep themselves: password: "${NAME}" in hosts/, password ${NAME} in a rendered frr.conf.
[ $# -eq 0 ] && exit 0
bad=$(grep -nHE 'password:?[[:space:]]' "$@" | grep -vE 'password:?[[:space:]]+"?\$\{[A-Z0-9_]+\}"?[[:space:]]*$')
[ -z "$bad" ] && exit 0
echo 'A password in clear. Write ${NAME} and keep the value in /etc/gitops/secrets on the routers:'
echo "$bad"
exit 1
SH
chmod 755 tools/no-secrets
grep -q "id: no-secrets" .pre-commit-config.yaml || cat >> .pre-commit-config.yaml <<'YAML'
      - id: no-secrets
        name: no passwords in clear
        entry: tools/no-secrets
        language: unsupported_script
        files: ^(hosts/|r[0-9]+/)
YAML
git add tools/no-secrets .pre-commit-config.yaml
git diff --cached --quiet || git commit -q -m "pre-commit: refuse passwords in clear"
true
