# Task 1: the security team's kit in the repository, a policy job in the pipeline, and a pull request it fails
R=/root/routers; for i in $(seq 180); do [ -d $R/.git ] && break; sleep 1; done; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@"; }
git fetch -q origin
if ! git cat-file -e origin/main:tools/policy.py 2>/dev/null; then
  git switch -q -C policy-stage origin/main
  mkdir -p policy
  cp /root/policy-kit/policy.py tools/policy.py
  cp /root/policy-kit/rules.yml /root/policy-kit/waivers.yml policy/
  python3 - <<'PY'
import pathlib
p = pathlib.Path(".gitea/workflows/pipeline.yaml")
s = p.read_text()
job = """  policy:
    needs: lint
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render both environments
        run: python3 tools/render.py staging prod
      - name: Every router meets policy/rules.yml
        run: python3 tools/policy.py staging prod

"""
if "  policy:\n" not in s:
    s = s.replace("  staging:\n", job + "  staging:\n", 1)
s = s.replace("  staging:\n    needs: validate\n", "  staging:\n    needs: [validate, policy]\n")
s = s.replace("  prod:\n    needs: validate\n", "  prod:\n    needs: [validate, policy]\n")
p.write_text(s)
PY
  git add -A && git commit -qm "pipeline: a policy stage, with the security team's rules" && git push -q -f -u origin policy-stage
  [ -n "$(api GET "/pulls?state=open&limit=50" | jq -r '.[] | select(.head.label == "policy-stage") | .number')" ] || pr open
  git switch -q main
fi
# wait for the policy job's verdict on the pull request
for i in $(seq 60); do
  n=$(api GET "/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.label == "policy-stage")][0].number // empty')
  s=$(api GET "/commits/$(api GET /pulls/$n | jq -r .head.sha)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / policy (pull_request)")] | sort_by(-.id) | .[0].status // "none"')
  case $s in success|failure) break ;; esac; sleep 3
done
