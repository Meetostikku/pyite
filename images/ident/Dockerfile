# pyite/ident: the node image of the Identity area (labs/id-*): directory servers, their clients, and later the
# Kerberos, Samba AD and AAA servers. One image for every node of those labs, so a client and a server differ
# only in what the lab's init script starts. Every service here is installed disabled: a lab enables what it needs
# (`systemctl enable --now`), so a client node never runs a directory server.
#   - everything pyite/linux has (systemd as process 1, nf-links, pyite-init, OpenSSH, tcpdump, nginx, man pages):
#     a lab node uses it as a pyite/linux node (group: host, exec: [pyite-init], configs/<node>.sh bound to
#     /pyite-init.sh)
#   - id-ldap: OpenLDAP (slapd with its overlay modules, ldap-utils) and SSSD with its LDAP provider, NSS, PAM and
#     sudo plugins; pyite-lab-ca, which makes a lab's certificate authority and certificates at lab start (no key
#     is ever in the image)
#   - id-kerberos: MIT Kerberos (KDC, kadmind, client tools), Apache with mod_auth_gssapi, BIND, faketime, SASL
#     GSSAPI for LDAP and SSSD's Kerberos provider
#   - id-ad: Samba AD DC and member server, smbclient, adcli and SSSD's AD provider
#   - id-sso: Apache's OpenID Connect (mod_auth_openidc) and SAML (mod_auth_mellon) modules, xmlsec1, jq,
#     pyite-sso-walk (a scripted browser for ws1)
#   - id-aaa: FreeRADIUS 3.2 with its LDAP module and client tools, and tac_plus-ng (TACACS+), built from a
#     pinned source commit
# Later modules add one RUN block each, as images/linux does (docs/plans: Identity PLAN §6).
# Built by scripts/install.sh after pyite/linux.
#
# Inputs, each pinned:
#   - FROM pyite/linux:latest, the local image install.sh builds just before this one (itself pinned by digest and
#     DEBIAN_SNAPSHOT, with its own lock)
#   - tac_plus-ng: a commit of github.com/MarcJHuber/event-driven-servers, by sha256 (build stage tacplus-ng)
#   - Debian's packages from snapshot.debian.org at DEBIAN_SNAPSHOT, the same time as images/linux/Dockerfile (keep
#     the two equal); lock.txt lists every package and the last step checks it
ARG DEBIAN_SNAPSHOT=20261217T050000Z

# id-aaa: tac_plus-ng (Marc Huber's event-driven-servers: the TACACS+ server, its MAVIS LDAP back end
# ldapmavis-mt, and spawnd) isn't packaged by Debian. Built here from a pinned commit of the project's GitHub
# repository, checked by sha256, with Debian's compilers and headers from the same snapshot; only the installed
# files go into the image. License: BSD-style with an acknowledgment clause (the repository's LICENSE), kept as
# /usr/local/share/doc/tac_plus-ng/LICENSE. "This product includes software developed by Marc Huber
# (Marc.Huber@web.de)."
FROM pyite/linux:latest AS tacplus-ng
ARG DEBIAN_SNAPSHOT
ARG TACPLUS_NG_COMMIT=5c1a5bcd8bcdbb7b5182dc1c3e9f237e9c33b546
ARG TACPLUS_NG_SHA256=5c4e4093a834866901a97d9d3faeced806aa16afb80e7c7cb094ddbc6b1ece67
RUN sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot && \
    apt-get update && apt-get install -y --no-install-recommends gcc make libc6-dev perl libpcre2-dev libssl-dev \
      libldap-dev && \
    curl -fsSL -o /tmp/eds.tar.gz "https://github.com/MarcJHuber/event-driven-servers/archive/$TACPLUS_NG_COMMIT.tar.gz" && \
    echo "$TACPLUS_NG_SHA256  /tmp/eds.tar.gz" | sha256sum -c - && \
    mkdir /src && tar -C /src --strip-components=1 -xzf /tmp/eds.tar.gz && cd /src && \
    ./configure --prefix=/usr/local --without-curl --without-sctp --without-ares tac_plus-ng mavis spawnd && \
    make && make install INSTALLROOT=/out && \
    install -D -m 644 LICENSE /out/usr/local/share/doc/tac_plus-ng/LICENSE && \
    test -x /out/usr/local/sbin/tac_plus-ng && test -x /out/usr/local/sbin/ldapmavis-mt
FROM pyite/linux:latest
ARG DEBIAN_SNAPSHOT
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot

# id-ldap: OpenLDAP and SSSD.
#   slapd: Debian's postinst would make a database named after the build machine's domain; the debconf answer
#   no_configuration leaves /etc/ldap/slapd.d and /var/lib/ldap empty, so the lab builds its own cn=config
#   (lab ldap-directory-tree). slapd.service is disabled until a lab starts it. libldap-common: the clients' default
#   /etc/ldap/ldap.conf (TLS_CACERT is the system CA bundle).
#   SSSD: sssd-ldap (the LDAP provider, with sssd-common), sssd-tools (sssctl, sss_cache), sssd-dbus (the
#   InfoPipe responder sssctl domain-list and domain-status ask), libnss-sss and
#   libpam-sss (their postinst add sss to /etc/nsswitch.conf and pam_sss to the PAM stacks through
#   pam-auth-update), libsss-sudo (sudo rules from the directory). sssd.service is disabled and has no sssd.conf,
#   so nothing asks a directory until a lab writes one. pam_mkhomedir on, so a directory user's first login gets
#   a home folder. pam_pwquality (from pyite/linux, which turns its profile off) on again: Debian's sss profile
#   has pam_sss use_authtok, which takes the new password from the module above it, and pam_unix doesn't ask a
#   user it doesn't know, so without pam_pwquality passwd sends a directory user's change with no new password
#   and SSSD answers System error (#1939).
RUN echo 'slapd slapd/no_configuration boolean true' | debconf-set-selections && \
    apt-get update && apt-get install -y --no-install-recommends \
      slapd ldap-utils libldap-common sssd-ldap sssd-tools sssd-dbus libnss-sss libpam-sss libsss-sudo openssl && \
    rm -rf /var/lib/apt/lists/* && \
    pam-auth-update --enable mkhomedir pwquality && grep -q pam_pwquality /etc/pam.d/common-password && \
    systemctl disable slapd sssd >/dev/null 2>&1; \
    ! systemctl is-enabled slapd >/dev/null 2>&1 && ! systemctl is-enabled sssd >/dev/null 2>&1 && \
    [ -z "$(ls -A /etc/ldap/slapd.d 2>/dev/null)" ]
COPY --chmod=0755 pyite-lab-ca /usr/local/sbin/pyite-lab-ca
# The sudo project's LDAP schema in cn=config form (sudoRole: sudoUser, sudoHost, sudoCommand ...), for lab
# ldap-directory-sudo. Debian 13 ships sudo without it, so it is the file of the sudo release Debian packages
# (1.9.16p2), pinned by sha256; installed beside OpenLDAP's own schemas. sudo's license (ISC-style) is in
# /usr/share/doc/sudo/copyright.
ARG SUDO_SCHEMA=https://raw.githubusercontent.com/sudo-project/sudo/SUDO_1_9_16p2/docs/schema.olcSudo
ARG SUDO_SCHEMA_SHA256=b4ce3709d0e48472f89cdfb55d76d2c8861e83f7ea0302cec49940bf3665e0fe
RUN curl -fsSL -o /etc/ldap/schema/sudo.ldif "$SUDO_SCHEMA" && \
    echo "$SUDO_SCHEMA_SHA256  /etc/ldap/schema/sudo.ldif" | sha256sum -c - && chmod 644 /etc/ldap/schema/sudo.ldif

# id-kerberos: MIT Kerberos, a web server that takes Kerberos, a DNS server, and faketime.
#   krb5-kdc and krb5-admin-server (the KDC and kadmind), krb5-user (kinit, klist, kvno, ktutil). Debconf's
#   krb5-config answers are left at their defaults: the lab writes its own /etc/krb5.conf and kdc.conf, and no
#   realm database exists until a lab makes one (kdb5_util create, lab kerberos-realm). Both services are disabled.
#   krb5-kpropd: kpropd, which receives the database on a replica KDC (lab krb-tickets-replica), disabled too.
#   apache2 with libapache2-mod-auth-gssapi (SPNEGO, RFC 4559), disabled, so nginx from pyite/linux stays the
#   default web server of other labs. bind9: the realm's DNS (ns1). Its postinst writes /etc/bind/rndc.key; no key
#   may be in the image, so it is deleted here and a lab that starts named makes its own (rndc-confgen -a).
#   faketime (libfaketime): one process sees a clock ahead or behind; a container must never set the clock, which
#   is the VM's and every lab's (lab kerberos-time-dns). libsasl2-modules-gssapi-mit: LDAP binds with a Kerberos
#   ticket (SASL GSSAPI). sssd-krb5: SSSD's Kerberos provider (id-ad).
RUN apt-get update && apt-get install -y --no-install-recommends \
      krb5-kdc krb5-admin-server krb5-kpropd krb5-user apache2 libapache2-mod-auth-gssapi bind9 faketime \
      libsasl2-modules-gssapi-mit sssd-krb5 && \
    rm -rf /var/lib/apt/lists/* && \
    systemctl disable krb5-kdc krb5-admin-server krb5-kpropd apache2 named >/dev/null 2>&1; \
    rm -f /etc/bind/rndc.key && \
    ! systemctl is-enabled krb5-kdc >/dev/null 2>&1 && ! systemctl is-enabled krb5-kpropd >/dev/null 2>&1 && \
    ! systemctl is-enabled apache2 >/dev/null 2>&1 && \
    ! systemctl is-enabled named >/dev/null 2>&1 && [ ! -e /etc/bind/rndc.key ] && \
    [ -z "$(ls /var/lib/krb5kdc 2>/dev/null | grep -v '^kadm5.acl$')" ]

# id-ad: Samba as an Active Directory domain controller and as a domain member, and the Linux join tools.
#   samba-ad-dc (the DC: its own LDAP, Kerberos KDC, DNS and replication) with samba-ad-provision, which holds the
#   AD schema files `samba-tool domain provision` reads: it is only a Recommends of samba-ad-dc, so without it
#   here provisioning fails (trial T1, Dec 24). samba-dsdb-modules and samba-vfs-modules (sysvol ACLs, the file
#   server's VFS modules), smbclient (smbclient --use-kerberos from ws1), ldb-tools (ldbsearch on a DC's
#   database), attr (getfattr: the security.NTACL attribute sysvol keeps), adcli (joins a Linux server to the
#   domain and writes its keytab), sssd-ad (SSSD's AD provider: users, groups, logins and dynamic DNS for a
#   member). winbind and libnss-winbind: a Samba member file server (security = ads) maps domain users and groups
#   to Linux IDs through winbindd (lab ad-domain-file-share). libnss-winbind's postinst adds winbind to
#   /etc/nsswitch.conf; it is taken out again, so other nodes' lookups are unchanged until a lab adds it.
#   libpam-winbind is left out: logins to Linux members go through SSSD. realmd is left out: in a container it
#   refuses to join, asking PackageKit for packages that are present, so the labs join with adcli and an
#   sssd.conf the learner can read. Debian's postinst writes
#   /etc/samba/smb.conf for a standalone server; a DC's provision and a member's setup write their own, so it is
#   removed. samba-ad-dc, smbd, nmbd and winbind are disabled; samba-ad-dc is masked by Debian until a lab
#   unmasks it.
RUN apt-get update && apt-get install -y --no-install-recommends \
      samba samba-ad-dc samba-ad-provision samba-dsdb-modules samba-vfs-modules smbclient ldb-tools attr \
      winbind libnss-winbind adcli sssd-ad && \
    rm -rf /var/lib/apt/lists/* && \
    systemctl disable samba-ad-dc smbd nmbd winbind >/dev/null 2>&1; \
    rm -f /etc/samba/smb.conf && \
    sed -i -E '/^(passwd|group|shadow):/ s/ winbind//' /etc/nsswitch.conf && ! grep -q winbind /etc/nsswitch.conf && \
    ! systemctl is-enabled smbd >/dev/null 2>&1 && ! systemctl is-enabled samba-ad-dc >/dev/null 2>&1 && \
    [ -z "$(ls -A /var/lib/samba/private 2>/dev/null)" ] && \
    [ -e /usr/share/samba/setup/ad-schema/AD_DS_Attributes_Windows_Server_v1903.ldf ]

# id-sso: web apps that sign users in at the lab's identity provider (pyite/keycloak).
#   libapache2-mod-auth-openidc: Apache as an OpenID Connect relying party (app1) and as a resource server that
#   checks access tokens (api1). libapache2-mod-auth-mellon: Apache as a SAML 2.0 service provider (app2), with
#   xmlsec1 to read and check a signed assertion by hand. jq reads token and discovery JSON. Debian's postinst
#   enables both modules; they are turned off again, so they stay off until a lab enables them (a2enmod).
RUN apt-get update && apt-get install -y --no-install-recommends \
      libapache2-mod-auth-openidc libapache2-mod-auth-mellon xmlsec1 jq && \
    rm -rf /var/lib/apt/lists/* && \
    a2dismod -q -f auth_openidc auth_mellon >/dev/null && a2disconf -q auth_openidc >/dev/null && \
    ! [ -e /etc/apache2/mods-enabled/auth_openidc.load ] && ! [ -e /etc/apache2/mods-enabled/auth_mellon.load ] && \
    [ -e /usr/lib/apache2/modules/mod_auth_openidc.so ] && [ -e /usr/lib/apache2/modules/mod_auth_mellon.so ]
# pyite-sso-walk: ws1's scripted browser (Python standard library only): signs in to a lab app as a browser
# does and prints each redirect, so every learner can do the sign-in tasks, including on Windows (#1565)
COPY --chmod=755 pyite-sso-walk /usr/local/bin/pyite-sso-walk

# id-aaa: RADIUS and TACACS+ servers that read the directory.
#   freeradius 3.2.7 with freeradius-ldap (rlm_ldap: users, passwords by bind and groups from OpenLDAP) and
#   freeradius-utils (radtest, radclient, radsniff). Debian's postinst makes snakeoil certificates under
#   /etc/freeradius/3.0/certs; no key may be in the image, so they are deleted: a lab's own CA (pyite-lab-ca)
#   issues the server's certificate at lab start. freeradius.service is disabled.
#   tac_plus-ng from the build stage above (/usr/local/sbin/tac_plus-ng, ldapmavis-mt, its libraries in
#   /usr/local/lib), started only by a lab's init script; libpcre2 and libldap are already here for it.
RUN apt-get update && apt-get install -y --no-install-recommends freeradius freeradius-ldap freeradius-utils && \
    rm -rf /var/lib/apt/lists/* && \
    systemctl disable freeradius >/dev/null 2>&1; \
    rm -f /etc/freeradius/3.0/certs/*.pem /etc/freeradius/3.0/certs/*.key /etc/freeradius/3.0/certs/*.crt \
      /etc/freeradius/3.0/certs/*.csr /etc/freeradius/3.0/certs/*.der /etc/freeradius/3.0/certs/*.p12 \
      /etc/freeradius/3.0/certs/dh 2>/dev/null; \
    ! systemctl is-enabled freeradius >/dev/null 2>&1 && \
    [ -z "$(find /etc/freeradius/3.0/certs -name '*.key' -o -name '*.pem' -o -name '*.p12' -o -name dh)" ]
COPY --from=tacplus-ng /out/usr/local/ /usr/local/
RUN ldconfig && /usr/local/sbin/tac_plus-ng -v >/dev/null 2>&1; ldd /usr/local/sbin/tac_plus-ng /usr/local/sbin/ldapmavis-mt | \
    { ! grep -q "not found"; }

# Each block above may add files pyite/linux has already dealt with: vendor sysctl files (only their net.* lines
# are kept, as in images/linux; a lab container shares the VM's kernel) and SSH host keys or a machine ID (none
# may be in the image). Same rules as pyite/linux, run again after this image's packages.
RUN for f in /usr/lib/sysctl.d/*.conf; do \
      n=$(basename "$f"); [ -f "/etc/sysctl.d/$n" ] && continue; \
      { echo "# pyite: only the net.* lines of $f; the other keys are the VM's own (images/linux/Dockerfile)"; \
        grep -E '^[[:space:]]*-?net[.]' "$f" || true; } > "/etc/sysctl.d/$n"; \
    done; \
    : > /etc/machine-id && rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub

# the last steps: Debian's own sources file back, and the installed packages must match lock.txt
RUN mv /etc/apt/debian.sources.pyite /etc/apt/sources.list.d/debian.sources && rm /etc/apt/apt.conf.d/99pyite-snapshot
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
