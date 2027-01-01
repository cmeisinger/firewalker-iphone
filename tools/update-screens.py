#!/usr/bin/env python3
"""Copy Firewalker's screens into Web/screens/, from one commit of a clone of Firewalker.

    python3 tools/update-screens.py ../firewalker [COMMIT]

Without a commit it takes origin/main. The script is put together as Firewalker's own build.rs does it.
"""

import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

SCREENS = Path(__file__).resolve().parent.parent / "Web" / "screens"
FILES = ["index.html", "app.css", "logo.svg", "microphone.svg", "stripes.svg", "stripes-yellow.svg",
         "stripes-white.svg", "icon-180.png", "icon-512.png", "manifest.webmanifest"]


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    clone, commit = sys.argv[1], (sys.argv[2:] or ["origin/main"])[0]

    def git(*words):
        return subprocess.run(["git", "-C", clone, *words], check=True, capture_output=True).stdout

    commit = git("rev-parse", "--verify", f"{commit}^{{commit}}").decode().strip()

    def read(path):
        return git("show", f"{commit}:{path}")

    names = [f"{name}.js" for name in read("web/app/order.txt").decode().splitlines()]
    there = git("ls-tree", "--name-only", f"{commit}:web/app").decode().split()
    if sorted(names) != sorted(name for name in there if name.endswith(".js")):
        sys.exit("web/app/order.txt has to name each file there once.")
    version = re.search(r'^version = "(.+?)"', read("Cargo.toml").decode(), re.MULTILINE).group(1)
    script = b"".join(read(f"web/app/{name}") for name in names) + f'write("version", "{version}");\n'.encode()
    files = {name: read(f"web/{name}") for name in FILES}

    shutil.rmtree(SCREENS, ignore_errors=True)
    SCREENS.mkdir(parents=True)
    for name, contents in {**files, "app.js": script}.items():
        (SCREENS / name).write_bytes(contents)
    about = json.dumps({"commit": commit, "version": version}, indent=2) + "\n"
    (SCREENS / "from.json").write_text(about, encoding="utf-8")
    print(f"The screens are now from Firewalker {version}, commit {commit[:7]}.")


main()
