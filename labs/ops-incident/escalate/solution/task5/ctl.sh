# Task 5: the status page back at identified with the wider scope and SEV-1's cadence, and priya's update
. /usr/local/lib/sol-lib.sh
gitea
step "task5: start"
inc show | grep -q '^/status identified: The shop is down for all' || inc say "/status identified: The shop is down for all customers again. A problem in one of our Internet providers' networks affects every visitor now, not only some. We are working with the provider and on a second way in. Next update in 15 minutes." || exit 1
inc show | grep -q '^Update for @priya.*SEV-1' || inc say "$(printf 'Update for @priya (SEV-1)\nImpact: since a few minutes ago no customer can load the shop, on and off; the one Internet connection we had left is failing on the provider'"'"'s side.\nDoing: dana is on the phone with the provider; we are bringing back our other connection.\nNext update: in 15 minutes, or sooner if anything changes.')" || exit 1
bots; c1() { [ "$(inc show | grep -c '^Status page updated')" -ge "$(inc show | grep -cE '^/status (investigating|identified|monitoring|resolved):')" ]; }
waitfor "statuspage to show every update" 60 c1
step "task5: done"
