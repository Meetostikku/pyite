# pyite/voip: the PYITE host node plus open-source telephony, for the IP telephony labs (24-ip-telephony).
#   - Asterisk (PBX: registrar, dial plan, media; GPL-2.0) with its English prompts
#   - Kamailio (SIP proxy and registrar; GPL-2.0)
#   - SIPp (scripted SIP calls and load; GPL-2.0-or-later)
#   - pjsua from pjproject (a command-line SIP phone that sends real RTP audio; GPL-2.0)
#   - sngrep (SIP ladder diagrams in the terminal; GPL-3.0) and sox (makes test audio)
# None of them is started by default: each lab's node config starts what it needs.
# Built by scripts/install.sh after pyite/host (it starts FROM pyite/host).

# pjsua: Alpine packages pjproject's libraries but not its pjsua command, so it is built here from the
# release source, without sound devices or video (a lab phone plays and records WAV files).
FROM alpine:3.20 AS pjsua
ARG PJ=2.14.1
RUN apk add --no-cache build-base linux-headers openssl-dev util-linux-dev curl && \
    curl -fsSL https://github.com/pjsip/pjproject/archive/refs/tags/$PJ.tar.gz | tar -xz -C /tmp && \
    cd /tmp/pjproject-$PJ && \
    ./configure --disable-video --disable-sound --disable-libyuv --disable-libwebrtc --disable-opencore-amr \
      --disable-silk --disable-sdl --disable-ffmpeg --disable-v4l2 --disable-openh264 CFLAGS="-O2" >/dev/null && \
    make dep >/dev/null 2>&1 && make -j"$(nproc)" >/dev/null 2>&1 && \
    install -m 755 pjsip-apps/bin/pjsua-* /usr/local/bin/pjsua

FROM pyite/host:latest
RUN apk add --no-cache asterisk asterisk-sounds-en asterisk-sounds-moh kamailio kamailio-db kamailio-utils \
      sipp sngrep sox libuuid
COPY --from=pjsua /usr/local/bin/pjsua /usr/local/bin/pjsua
# test audio: each phone plays its own tone (1001: 440 Hz, 1002: 660 Hz), 8 kHz mono as G.711 expects,
# so a capture shows whose voice is whose
RUN mkdir -p /usr/share/sounds/pyite && \
    sox -n -r 8000 -c 1 -b 16 /usr/share/sounds/pyite/tone-1001.wav synth 60 sine 440 vol 0.5 && \
    sox -n -r 8000 -c 1 -b 16 /usr/share/sounds/pyite/tone-1002.wav synth 60 sine 660 vol 0.5
COPY phone /usr/local/bin/phone
