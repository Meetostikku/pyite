# step-up: a browser flow with two levels of authentication (Keycloak's Condition - Level of Authentication):
# level 1 is the password, level 2 a one-time code, asked afresh each time it is requested (max age 0).
# The realm maps the acr values silver and gold to levels 1 and 2.
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
K=kcadm.sh
if ! $K get authentication/flows -r harbor --fields alias --format csv --noquotes | grep -qx browser-loa; then
  $K create authentication/flows -r harbor -s alias=browser-loa -s providerId=basic-flow -s topLevel=true -s builtIn=false \
    -s 'description=Step-up: level 1 password, level 2 one-time code'
  $K create authentication/flows/browser-loa/executions/execution -r harbor -s provider=auth-cookie
  $K create authentication/flows/browser-loa/executions/flow -r harbor -s alias=loa-forms -s type=basic-flow -s provider=registration-page-form
  $K create authentication/flows/loa-forms/executions/flow -r harbor -s alias=loa-level-1 -s type=basic-flow -s provider=registration-page-form
  $K create authentication/flows/loa-forms/executions/flow -r harbor -s alias=loa-level-2 -s type=basic-flow -s provider=registration-page-form
  $K create authentication/flows/loa-level-1/executions/execution -r harbor -s provider=conditional-level-of-authentication
  $K create authentication/flows/loa-level-1/executions/execution -r harbor -s provider=auth-username-password-form
  $K create authentication/flows/loa-level-2/executions/execution -r harbor -s provider=conditional-level-of-authentication
  $K create authentication/flows/loa-level-2/executions/execution -r harbor -s provider=auth-otp-form
  # requirements: the cookie or the forms; each level conditional; everything inside a level required
  $K get authentication/flows/browser-loa/executions -r harbor --fields id,displayName,providerId --format csv --noquotes </dev/null |
  while IFS=, read -r id name prov; do
    case "$name|$prov" in Cookie*|*auth-cookie) r=ALTERNATIVE;; loa-forms*) r=ALTERNATIVE;; loa-level-*) r=CONDITIONAL;; *) r=REQUIRED;; esac
    $K update authentication/flows/browser-loa/executions -r harbor -b "{\"id\":\"$id\",\"requirement\":\"$r\"}" </dev/null
  done
  # the two conditions: level 1 for 10 hours, level 2 only for the sign-in that asked for it
  i=0
  for id in $($K get authentication/flows/browser-loa/executions -r harbor --fields id,providerId --format csv --noquotes </dev/null | grep conditional-level | cut -d, -f1); do
    i=$((i+1)); [ $i = 1 ] && age=36000 || age=0
    $K create "authentication/executions/$id/config" -r harbor -s alias=loa-$i -s "config.\"loa-condition-level\"=$i" -s "config.\"loa-max-age\"=$age" </dev/null
  done
fi
$K update realms/harbor -s browserFlow=browser-loa -s 'attributes."acr.loa.map"="{\"silver\":1,\"gold\":2}"'
