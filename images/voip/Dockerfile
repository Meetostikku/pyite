# pyite/voip: the PYITE host node plus open-source telephony, for the IP telephony labs (24-ip-telephony).
#   - Asterisk (PBX: registrar, dial plan, media; GPL-2.0) with its English prompts
#   - Kamailio (SIP proxy and registrar; GPL-2.0)
#   - SIPp (scripted SIP calls and load; GPL-2.0-or-later)
#   - pjsua from pjproject (a command-line SIP phone that sends real RTP audio; GPL-2.0)
#   - sngrep (SIP ladder diagrams in the terminal; GPL-3.0) and sox (makes test audio)
#   - asterisk-srtp (res_srtp: encrypted RTP, built on libsrtp; GPL-2.0 / BSD-3-Clause)
#   - coturn (a STUN and TURN server, `turnserver`, for the ICE/STUN/TURN lab voip-nat-ice-turn; BSD-3-Clause)
# None of them is started by default: each lab's node config starts what it needs.
# Built by scripts/install.sh after pyite/host (it starts FROM pyite/host).

# pjsua: Alpine packages pjproject's libraries but not its pjsua command, so it is built here from the
# release source, without sound devices or video (a lab phone plays and records WAV files).
# pjsua-sips-contact.patch: when pjsua answers a sips: INVITE (or one whose top Record-Route or Contact
# is sips:) on a local account, its 200 OK Contact is sips: as RFC 3261 §12.1.1 requires; unpatched
# it is sip:, and Asterisk's pjproject then ends the call ("SIPS Required", #905)
# PJMEDIA_SRTP_HAS_DTLS: pjsua can key SRTP with DTLS-SRTP (RFC 5763/5764, --srtp-keying=1) as well as SDES; it is
# off in pjproject's defaults, so without it pjsua offers a=crypto only (#1320).
# alpine 3.25.1 (the multi-architecture index digest)
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS pjsua
ARG PJ=2.14.1 PJ_SHA256=6140f7a97e318caa89c17e8d5468599671c6eed12d64a7c160dac879ba004c68
COPY pjsua-sips-contact.patch /tmp/
RUN apk add --no-cache build-base linux-headers openssl-dev util-linux-dev curl && \
    curl -fsSL -o /tmp/pj.tgz https://github.com/pjsip/pjproject/archive/refs/tags/$PJ.tar.gz && \
    echo "$PJ_SHA256  /tmp/pj.tgz" | sha256sum -c - && tar -xzf /tmp/pj.tgz -C /tmp && \
    cd /tmp/pjproject-$PJ && patch -p1 < /tmp/pjsua-sips-contact.patch && \
    printf '#define PJMEDIA_SRTP_HAS_DTLS 1\n' > pjlib/include/pj/config_site.h && \
    ./configure --disable-video --disable-sound --disable-libyuv --disable-libwebrtc --disable-opencore-amr \
      --disable-silk --disable-sdl --disable-ffmpeg --disable-v4l2 --disable-openh264 CFLAGS="-O2" >/dev/null && \
    make dep >/dev/null 2>&1 && make -j"$(nproc)" >/dev/null 2>&1 && \
    install -m 755 pjsip-apps/bin/pjsua-* /usr/local/bin/pjsua

FROM pyite/host:latest
RUN apk add --no-cache asterisk asterisk-srtp asterisk-sounds-en asterisk-sounds-moh kamailio kamailio-db \
      kamailio-utils sipp sngrep sox libuuid coturn && \
    # Alpine's asterisk ships two voicemail builds; with autoload the IMAP one loads first and the
    # file-spool app_voicemail the labs use shows Not Running (#861), so the image keeps only that one
    rm /usr/lib/asterisk/modules/app_voicemail_imap.so
COPY --from=pjsua /usr/local/bin/pjsua /usr/local/bin/pjsua
# test audio: each phone plays its own tone (1001: 440 Hz, 1002: 660 Hz), 8 kHz mono as G.711 expects,
# so a capture shows whose voice is whose
RUN mkdir -p /usr/share/sounds/pyite && \
    sox -n -r 8000 -c 1 -b 16 /usr/share/sounds/pyite/tone-1001.wav synth 60 sine 440 vol 0.5 && \
    sox -n -r 8000 -c 1 -b 16 /usr/share/sounds/pyite/tone-1002.wav synth 60 sine 660 vol 0.5
COPY phone /usr/local/bin/phone
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
