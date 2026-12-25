"""Copy hub items, what they name and the data they read: HUB DATA OUT TYPE:NAME..."""

import pathlib
import shutil
import sys

import yaml

HUB, DATA, OUT = (pathlib.Path(p) for p in sys.argv[1:4])
URL = "https://hub-data.crowdsec.net/"
STAGED = {"parsers", "postoverflows"}
KINDS = ("parsers", "scenarios", "postoverflows", "contexts", "collections")


def find(kind: str, name: str) -> pathlib.Path:
    pattern = f"{kind}/{'*/' if kind in STAGED else ''}{name}.y*ml"
    found = sorted(HUB.glob(pattern))
    if len(found) != 1:
        sys.exit(f"{kind}:{name}: {len(found)} files in the hub")
    return found[0]


def take(source: pathlib.Path, target: pathlib.Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() and target.read_bytes() != source.read_bytes():
        sys.exit(f"{target}: two different files")
    shutil.copyfile(source, target)


todo = [tuple(root.split(":", 1)) for root in sys.argv[4:]]
seen = set()
while todo:
    kind, name = todo.pop()
    if (kind, name) in seen:
        continue
    seen.add((kind, name))
    path = find(kind, name)
    documents = [d for d in yaml.safe_load_all(path.read_text()) if d]
    if kind == "collections":
        for sub in KINDS:
            todo += [(sub, item) for d in documents for item in d.get(sub) or []]
        unknown = {k for d in documents for k in d if k.startswith("appsec")}
        if unknown:
            sys.exit(f"{kind}:{name}: {unknown} is not handled")
        continue
    stage = path.relative_to(HUB / kind).parts[0] if kind in STAGED else ""
    take(path, OUT / "config" / kind / stage / f"{name.replace('/', '-')}.yaml")
    for item in (i for d in documents for i in d.get("data") or []):
        url = item.get("source_url", "")
        if not url.startswith(URL):
            sys.exit(f"{kind}:{name}: data from {url!r}, which is not pinned")
        take(DATA / url.removeprefix(URL), OUT / "data" / item["dest_file"])

count = {k: sum(1 for kind, _ in seen if kind == k) for k in KINDS}
if not count["scenarios"] or not count["parsers"]:
    sys.exit(f"nothing to detect with: {count}")
print(count)
