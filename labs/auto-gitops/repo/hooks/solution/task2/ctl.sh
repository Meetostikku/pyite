# Task 2: a second hook: the rendered frr.conf files must match hosts/ and the template
cd /root/routers
git switch -q hooks
grep -q "tools/render.py --check" .pre-commit-config.yaml || cat >> .pre-commit-config.yaml <<'YAML'
      - id: render-check
        name: rendered frr.conf matches hosts/ and the template
        entry: python3 tools/render.py --check
        language: unsupported
        files: ^(hosts/|templates/|tools/render\.py$|r[0-9]+/frr\.conf$)
        pass_filenames: false
YAML
git add .pre-commit-config.yaml
git diff --cached --quiet || git commit -q -m "pre-commit: refuse data that wasn't rendered"
true
