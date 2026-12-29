#!/bin/sh
# collection-check.sh FILE SHA256 [SHA256]: exit 0 when FILE's sha256 is one of the hashes given, else 1 (Gitea #2015).
# images/auto/collections.txt gives each tarball Galaxy's sha256 and may give a second one, the tarball built from the
# collection's GitHub tag (see that file). The image build (Dockerfile) and scripts/install.sh's cache both check with
# this, so they accept the same two hashes and nothing else. An argument that isn't 64 hex digits (an empty third
# field, or the "#" of a comment) is skipped.
f=$1
shift
[ -f "$f" ] || exit 1
if command -v sha256sum >/dev/null 2>&1; then h=$(sha256sum "$f"); else h=$(shasum -a 256 "$f"); fi
h=${h%% *}
for want in "$@"; do
  case $want in ''|*[!0-9a-f]*) continue ;; esac
  [ "${#want}" -eq 64 ] && [ "$h" = "$want" ] && exit 0
done
exit 1
