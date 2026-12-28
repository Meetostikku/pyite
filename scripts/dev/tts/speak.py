"""Render narration clips inside the pyite/tts image (scripts/dev/narrate.py drives it).

stdin: one JSON object per line, {"text": "...", "out": "/out/x.mp3", "voice": optional (af_heart),
"speed": optional}. Each clip is written as MP3 (every browser plays it); stdout gets one JSON line
per clip, {"out": ..., "seconds": ...}. Runs offline: the models are baked into the image (or, for
narrate.py's native run on the Mac, copied out of it; PYITE_TTS_VOICES names that folder).
"""
import json
import os
import sys

import soundfile as sf

_kokoro = None


def kokoro(text, voice, speed):
    global _kokoro
    if _kokoro is None:
        from kokoro_onnx import Kokoro
        d = os.environ.get("PYITE_TTS_VOICES", "/opt/tts/voices")   # narrate.py's native run points it at its copy
        _kokoro = Kokoro(f"{d}/kokoro/kokoro-v1.0.onnx", f"{d}/kokoro/voices-v1.0.bin")
    return _kokoro.create(text, voice=voice or "af_heart", speed=speed or 1.0, lang="en-us")


for line in sys.stdin:
    if not line.strip():
        continue
    job = json.loads(line)
    samples, rate = kokoro(job["text"], job.get("voice"), job.get("speed"))
    sf.write(job["out"], samples, rate, format="MP3", subtype="MPEG_LAYER_III")
    print(json.dumps({"out": job["out"], "seconds": round(len(samples) / rate, 3)}), flush=True)
