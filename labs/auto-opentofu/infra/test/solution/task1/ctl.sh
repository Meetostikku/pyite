# Task 1: canonical formatting everywhere, then validate each root module
. /root/infra/secrets/dns.env
cd /root/infra
tofu fmt -recursive -no-color
tofu fmt -check -recursive -no-color && echo "fmt: clean"
for root in live envs/staging; do (cd "$root" && tofu validate -no-color); done
