kadmin.local -q "addprinc -pw Alice-2026 alice" >/dev/null
kadmin.local -q "addprinc -pw Bob-2026 bob" >/dev/null
kadmin.local -q "addprinc -pw Admin-2026 alice/admin" >/dev/null
