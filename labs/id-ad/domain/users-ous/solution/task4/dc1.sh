samba-tool domain passwordsettings pso show admins-pso >/dev/null 2>&1 ||
  samba-tool domain passwordsettings pso create admins-pso 1 --min-pwd-length=16 --complexity=on --history-length=24 \
    --account-lockout-threshold=5 --account-lockout-duration=30 --reset-account-lockout-after=30 >/dev/null
samba-tool domain passwordsettings pso show-user administrator | grep -q admins-pso ||
  samba-tool domain passwordsettings pso apply admins-pso "Domain Admins" >/dev/null
