#!/usr/bin/env python3
"""Push a release's tested lab images to the registry, pinned by digest, and write prebuilt.yaml.

The images pushed are the ones the release's lab tests ran on: the pyite/<name>:latest images in each test VM
(one per CPU architecture), never a fresh build. Each must carry the org.pyite.context label install.sh puts on
it, equal to this tree's context hash (labctl/pyite/imagesets.py), so an image built from another checkout is
refused. Two steps:

  1. In each test VM (arm64: the Mac's, amd64: the Yoga's), from the release's tree:
       release-images.py arch --release v0.3.2 [--dry-run]
     tags every built image <registry>/<name>:<release>-<arch>, pushes it, and writes
     .run/release/images-<release>-<arch>.json (each image's context hash and pushed digest).
  2. On one machine, with both files:
       release-images.py index --release v0.3.2 FILE_ARM64 FILE_AMD64 [--dry-run] [--write prebuilt.yaml]
     joins each image's two digests into one multi-arch index <registry>/<name>:<release> (docker buildx
     imagetools create), reads the index digest back, and writes prebuilt.yaml. An image whose two context hashes
     differ, or that one file lacks, is left out (installs build it).

Pushing publishes the images: the registry is public. Log in first (docker login ghcr.io) and only push a
release the user has approved. --dry-run prints every docker command and changes nothing.
"""
import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import imagesets  # noqa: E402

DOCKER = os.environ.get("PYITE_DOCKER", "docker")   # tests: a stand-in
ARCHES = {"aarch64": "arm64", "arm64": "arm64", "x86_64": "amd64", "amd64": "amd64"}


def run(argv, dry, capture=False):
    if dry:
        print("  would run:", " ".join(argv))
        return ""
    r = subprocess.run(argv, capture_output=capture, text=True)
    if r.returncode:
        sys.exit(f"failed: {' '.join(argv)}\n{(r.stderr or '').strip()}")
    return (r.stdout or "").strip()


def query(argv):
    """A read-only docker query, run even in a dry run; '' when it fails."""
    r = subprocess.run(argv, capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else ""


def registry_of(pre_file, given):
    return (given or imagesets.load_prebuilt(pre_file)["registry"]).rstrip("/")


def cmd_arch(a):
    spec = imagesets.load()
    reg = registry_of(a.prebuilt, a.registry)
    if not reg:
        sys.exit("no registry: give --registry or set registry: in prebuilt.yaml")
    memo, wrong, images = {}, [], {}
    arch = ARCHES.get(query([DOCKER, "version", "-f", "{{.Server.Arch}}"]) or os.uname().machine)
    if not arch:
        sys.exit("can't tell this Docker's CPU architecture")
    for name in spec["builds"]:
        want = imagesets.context_hash(REPO, name, memo)
        got = query([DOCKER, "image", "inspect", "-f", '{{ index .Config.Labels "%s" }}' % imagesets.CONTEXT_LABEL,
                     f"pyite/{name}:latest"])
        if got != want:
            wrong.append(f"pyite/{name}:latest: " + ("not here" if not got else f"built from context {got[:12]}, "
                                                     f"this tree is {want[:12]}"))
            continue
        images[name] = want
    if wrong:
        sys.exit("these images aren't this tree's tested builds (run scripts/install.sh, then the lab tests):\n  "
                 + "\n  ".join(wrong))
    out = {"release": a.release, "registry": reg, "arch": arch, "images": {}}
    for name, ctx in images.items():
        tag = f"{reg}/{name}:{a.release}-{arch}"
        print(f"push {tag}")
        run([DOCKER, "tag", f"pyite/{name}:latest", tag], a.dry_run)
        run([DOCKER, "push", "-q", tag], a.dry_run)
        digest = "sha256:" + "0" * 64 if a.dry_run else ""
        if not a.dry_run:
            for rd in json.loads(query([DOCKER, "image", "inspect", "-f", "{{json .RepoDigests}}", tag]) or "[]"):
                if rd.startswith(f"{reg}/{name}@"):
                    digest = rd.split("@", 1)[1]
            if not digest:
                sys.exit(f"pushed {tag}, but Docker reports no digest for it")
        out["images"][name] = {"context": ctx, "digest": digest}
    dest = Path(a.out or REPO / ".run" / "release" / f"images-{a.release}-{arch}.json")
    if a.dry_run:
        print(f"dry run: would write {dest}")
        return 0
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    print(f"wrote {dest}: {len(out['images'])} images for {arch}")
    return 0


def write_prebuilt(path, reg, release, images):
    """prebuilt.yaml with its comment header kept and the data below it replaced."""
    p = Path(path)
    head = [ln for ln in (p.read_text().splitlines() if p.exists() else []) if ln.startswith("#")]
    lines = head + [f"registry: {reg}", f'release: "{release}"']
    if images:
        lines.append("images:")
        lines += [f'  {n}: {{digest: "{v["digest"]}", context: "{v["context"]}"}}' for n, v in sorted(images.items())]
    else:
        lines.append("images: {}")
    p.write_text("\n".join(lines) + "\n")


def cmd_index(a):
    files = [json.loads(Path(f).read_text()) for f in a.files]
    for f, d in zip(a.files, files):
        if d.get("release") != a.release:
            sys.exit(f"{f} is for release {d.get('release')!r}, not {a.release}")
    regs = {d["registry"] for d in files}
    if len(regs) != 1:
        sys.exit(f"the files name different registries: {', '.join(sorted(regs))}")
    reg = regs.pop()
    arches = [d["arch"] for d in files]
    if len(set(arches)) != len(arches):
        sys.exit(f"two files for the same architecture: {', '.join(arches)}")
    names = sorted(set().union(*(d["images"] for d in files)))
    out, left = {}, []
    for name in names:
        per = [d["images"].get(name) for d in files]
        if None in per:
            left.append(f"{name}: not pushed for {', '.join(a_ for a_, p in zip(arches, per) if p is None)}")
            continue
        if len({p["context"] for p in per}) != 1:
            left.append(f"{name}: the architectures were built from different contexts")
            continue
        tag = f"{reg}/{name}:{a.release}"
        print(f"index {tag} ({', '.join(arches)})")
        run([DOCKER, "buildx", "imagetools", "create", "-t", tag, *[f"{reg}/{name}@{p['digest']}" for p in per]],
            a.dry_run)
        if a.dry_run:
            digest = "sha256:" + "0" * 64
        else:
            manifest = json.loads(run([DOCKER, "buildx", "imagetools", "inspect", tag, "--format", "{{json .Manifest}}"],
                                      False, capture=True) or "{}")
            digest = manifest.get("digest", "")
            if not digest.startswith("sha256:"):
                sys.exit(f"no index digest for {tag}")
        out[name] = {"digest": digest, "context": per[0]["context"]}
    for ln in left:
        print(f"left out (installs build it): {ln}")
    if a.dry_run:
        print(f"dry run: would write {len(out)} images to {a.write}")
        return 0
    write_prebuilt(a.write, reg, a.release, out)
    print(f"wrote {a.write}: {len(out)} images of {a.release}")
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("arch", help="push this VM's tested images for its CPU architecture")
    s.add_argument("--release", required=True)
    s.add_argument("--registry", help="default: prebuilt.yaml's registry")
    s.add_argument("--prebuilt", default=str(REPO / "prebuilt.yaml"))
    s.add_argument("--out", help="default: .run/release/images-<release>-<arch>.json")
    s.add_argument("--dry-run", action="store_true")
    s.set_defaults(fn=cmd_arch)
    s = sub.add_parser("index", help="join the architectures into multi-arch indexes and write prebuilt.yaml")
    s.add_argument("--release", required=True)
    s.add_argument("files", nargs="+", help="the images-<release>-<arch>.json files, one per architecture")
    s.add_argument("--write", default=str(REPO / "prebuilt.yaml"))
    s.add_argument("--dry-run", action="store_true")
    s.set_defaults(fn=cmd_index)
    a = ap.parse_args(argv)
    return a.fn(a)


if __name__ == "__main__":
    sys.exit(main())
