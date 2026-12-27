# Task 1: pre-commit with a yamllint hook, on a branch hooks, installed into .git/hooks and committed
cd /root/routers
git switch -q main && git pull -q --ff-only origin main
git switch -q -C hooks
cat > .yamllint <<'YAML'
# yamllint's own rules, with longer lines allowed and no "---" required at the top of a file
extends: default
rules:
  line-length:
    max: 120
  document-start: disable
YAML
cat > .pre-commit-config.yaml <<'YAML'
# Checks pre-commit runs before every commit. Every hook is local: it runs a tool already on this machine.
repos:
  - repo: local
    hooks:
      - id: yamllint
        name: yamllint (the data and this file)
        entry: yamllint
        language: unsupported
        types: [yaml]
YAML
pre-commit install
git add .yamllint .pre-commit-config.yaml
git diff --cached --quiet || git commit -q -m "pre-commit: yamllint on every YAML file"
true
