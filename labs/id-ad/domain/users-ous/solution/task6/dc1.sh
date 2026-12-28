samba-tool domain passwordsettings pso show contractors-pso >/dev/null 2>&1 ||
  samba-tool domain passwordsettings pso create contractors-pso 2 --account-lockout-threshold=3 \
    --account-lockout-duration=30 --reset-account-lockout-after=30 >/dev/null
samba-tool domain passwordsettings pso show-user grace 2>/dev/null | grep -q contractors-pso ||
  samba-tool domain passwordsettings pso apply contractors-pso contractors >/dev/null
samba-tool user show grace >/dev/null 2>&1 ||
  samba-tool user create grace Grace-2026 --userou=OU=Staff --given-name=Grace --surname=Harbor >/dev/null
samba-tool group listmembers contractors | grep -qx grace || samba-tool group addmembers contractors grace >/dev/null
samba-tool user setexpiry grace --days=90 >/dev/null
