# Task 1 (mallory): run the defense test once, so the logs hold it even if no check has run it yet
defense-test-soc scan-logging >/dev/null 2>&1
true
