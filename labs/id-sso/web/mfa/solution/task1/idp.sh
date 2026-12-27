# every person must set up a one-time-code authenticator: the required action Configure OTP, for new users by
# default and on every existing user who has none yet
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh update authentication/required-actions/CONFIGURE_TOTP -r harbor -s enabled=true -s defaultAction=true
for id in $(kcadm.sh get users -r harbor --fields id --format csv --noquotes); do
  kcadm.sh get "users/$id/credentials" -r harbor 2>/dev/null | grep -q '"type" : "otp"' && continue
  kcadm.sh update "users/$id" -r harbor -s 'requiredActions=["CONFIGURE_TOTP"]'
done
