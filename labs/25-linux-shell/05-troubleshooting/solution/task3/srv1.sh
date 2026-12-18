# results belong on standard output, so a redirect of the command catches them
sed -i 's/ >&2$//' /usr/local/bin/sitecheck
