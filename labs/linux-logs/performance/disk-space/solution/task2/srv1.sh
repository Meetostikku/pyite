p=$(systemctl show -p MainPID --value shopd)
for f in /proc/$p/fd/*; do
  case "$(readlink "$f")" in *"(deleted)") : > "$f" ;; esac
done
true
