#!/usr/bin/env bash
# Task 4: rack 2's node announces a graceful-restart time of 300 s to its leaf. The session
# starts again to carry the new value in its OPEN message.
set -euo pipefail
calicoctl patch bgppeer rack2-leaf -p '{"spec":{"maxRestartTime":"300s"}}' >/dev/null
sleep 30
