# Task 1: push the intent for lo0 with replace, then confirm there is no drift left
frr-api set replace '/frr-interface:lib/interface[name="lo0"]' @/opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh
