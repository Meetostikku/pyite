# Vulnerability data for 37-cyber-detect-respond

The vulnerability-management labs run offline, so images/linux-el/Dockerfile bakes their data into
/opt/pyite/vulndata when the image is built. PYITE keeps no copy of either file.

| File in the image | Source | Licence | How it is fixed in place |
|---|---|---|---|
| known_exploited_vulnerabilities.json | CISA's KEV catalog, from the cisagov/kev-data repository at one commit | CC0-1.0 | pinned: `KEV_COMMIT`, `KEV_SHA256` in the Dockerfile |
| org.almalinux.alsa-10.xml | AlmaLinux's public OVAL definitions for AlmaLinux 10, https://repo.almalinux.org/security/oval/org.almalinux.alsa-10.xml.bz2 | AlmaLinux's | fetched at build, like AlmaLinux's packages |

AlmaLinux publishes only the current OVAL file, so it can't be pinned. The build records what it fetched in
/opt/pyite/vulndata/SNAPSHOT: the URL, its sha256, AlmaLinux's own generation time (`oval_generated`), when
it was fetched, and the KEV commit and catalog version. Two installs built on different days can find
different advisories, so the labs never quote fixed counts: their checks compute what they expect from the
files in the image. `images/pins/pyite-lockcheck` compares installed packages only, so a newer OVAL file
never fails the build.

To move the KEV pin: put the new commit and its file's sha256 in the Dockerfile, rebuild, run the module's tests.
