# A class for video had been added above voice, matching every UDP port from 1024 up. Classes are tried
# in order and the first match wins, so the calls (UDP 4000) were put in the video class and sent over
# broadband with the uploads. Put voice first again and publish. (Voice then gets mark 1, the mark the
# running call's connection already carries, so the call moves at once; a narrower video class would also
# do, but then the call's connection keeps its old mark until it is removed with conntrack -D on br1.)
python3 - <<'PY'
import re
from pathlib import Path
p = Path("/etc/sdwan/intent.yaml")
text = p.read_text()
video = re.search(r"^  video: .*\n", text, re.M)
voice = re.search(r"^  voice: .*\n", text, re.M)
if video and voice and video.start() < voice.start():
    text = text.replace(voice.group(0), "", 1).replace(video.group(0), voice.group(0) + video.group(0), 1)
    p.write_text(text)
PY
sdwan-ctl publish >/dev/null 2>&1
true
