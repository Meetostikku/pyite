# the help desk resets bob's authenticator: his otp credential goes, and Configure OTP is due at his next sign-in
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
id=$(kcadm.sh get users -r harbor -q username=bob -q exact=true --fields id --format csv --noquotes)
for cid in $(kcadm.sh get "users/$id/credentials" -r harbor --fields id,type --format csv --noquotes </dev/null | grep ',otp$' | cut -d, -f1); do
  kcadm.sh delete "users/$id/credentials/$cid" -r harbor </dev/null
done
kcadm.sh update "users/$id" -r harbor -s 'requiredActions=["CONFIGURE_TOTP"]'
