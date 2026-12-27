# syntax=docker/dockerfile:1.7
# pyite/tts: the build-time narration voices for the narrated video walkthroughs (scripts/dev/narrate.py).
# Not a lab image: no lab starts it, and nothing here runs while a learner uses PYITE (no internet at
# runtime). Every download is pinned and checked by its sha256; the pip packages are pinned in
# requirements.lock. Licences: kokoro-onnx MIT, Kokoro-82M and its voices Apache-2.0; espeak-ng (bundled
# by espeakng-loader for phonemes) GPL-3.0. (Piper was trialled for the pilot and not kept, Dec 19.)
FROM python:3.12-slim-bookworm
ARG TARGETARCH
WORKDIR /opt/tts

# Kokoro-82M as ONNX (github.com/thewh1teagle/kokoro-onnx, model-files-v1.0).
ADD --checksum=sha256:7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5 \
    https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx voices/kokoro/
ADD --checksum=sha256:bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d \
    https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin voices/kokoro/
RUN chmod -R a+rX /opt/tts/voices
COPY requirements.lock .
RUN pip install --no-cache-dir --no-deps -r requirements.lock && pip check

COPY speak.py .
ENTRYPOINT ["python3", "/opt/tts/speak.py"]
