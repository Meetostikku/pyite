"""The landing page's sections: the preview's labs grouped by topic (browser/topics.json), not by module file.

A topic is the lab's labs/<folder> without its -frr suffix (ospf-frr → ospf). Sections come in topics.json's order,
then any topic it doesn't list. Inside one, labs keep their order in the module files (browser/modules: a series'
labs together, in its order) under the series' title, and the topic's troubleshooting labs come last."""
from __future__ import annotations

import json
from pathlib import Path

import yaml
from pyite import core
from pyite.validation import is_troubleshooting

HERE = Path(__file__).resolve().parent


def topic_of(lab: core.Lab) -> str:
    folder = lab.path.resolve().relative_to(core.LABS_DIR.resolve()).parts[0]
    return folder.removesuffix("-frr")


def _title(topic: str, titles: dict) -> str:
    if topic in titles:
        return titles[topic]
    for folder in (topic, topic + "-frr"):
        f = core.LABS_DIR / folder / "module.yaml"
        if f.is_file():
            t = (yaml.safe_load(f.read_text()) or {}).get("title")
            if t:
                return t.removesuffix(" (FRR)")
    return topic.replace("-", " ").capitalize()


def sections(labs: list[core.Lab]) -> list[dict]:
    cfg = json.loads((HERE / "topics.json").read_text())
    order, by = cfg["order"], {}
    for lab in labs:
        by.setdefault(topic_of(lab), []).append(lab)
    keys = [t for t in order if t in by] + [t for t in by if t not in order]
    out = []
    for t in keys:
        ls = sorted(by[t], key=lambda l: bool(is_troubleshooting(l)))   # stable: the module files' order
        out.append({"id": t, "title": _title(t, cfg.get("titles") or {}), "labs": [
            {"id": l.id, "title": l.title, "summary": l.data.get("summary", ""),
             "series": l.series["title"] if l.series else None,
             "troubleshooting": bool(is_troubleshooting(l))} for l in ls]})
    return out
