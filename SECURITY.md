# Security policy

## Supported versions

| Version | Security fixes |
|---|---|
| Latest tagged release (0.1.x) | Yes |
| Nightly build | Yes: fixes land in main first, so the next nightly carries them |
| Older releases | No: update to the latest release |

PYITE is a beta (version 0.x), so only the latest release gets fixes.

## Reporting a vulnerability

Please **don't open a public issue** for a security problem. Report it privately through this
repository's **Security** tab: **Report a vulnerability**. Include what you did, what happened, and the
version (release tag or nightly date) you used.

What to expect:

- an acknowledgement within a week;
- a fix in main and the next nightly as soon as one is ready, then in the next tagged release;
- credit in the changelog, if you'd like it.

## What counts

PYITE runs on your own computer: a virtual machine (VM) holds the lab containers and the web UI. A
security problem is anything that lets something **outside** that boundary get in, for example:

- a web page you visit driving the PYITE UI or its lab web pages;
- an imported lab pack doing more than the import screen told you it would;
- anything inside the VM changing files or running programs on your computer;
- the UI being reachable from another machine on your network in a default install.

Inside the VM, the UI is root **by design**: it runs commands in lab containers and starts and stops
labs. That, and the deliberately weak passwords and keys in lab configs (they are teaching material),
are not vulnerabilities.

The full security model, and what has been checked, is in [docs/SECURITY.md](docs/SECURITY.md).
