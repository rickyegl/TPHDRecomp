#!/usr/bin/env python3
"""Release notes from CHANGELOG.md: install instructions + the release's changes + checksums.

usage: notes.py CHANGELOG.md VERSION SHA256SUMS.txt [--devel COMMIT] > notes.md

--devel: notes for a rolling development pre-release; VERSION is then "Next update", the block
of unreleased changes.

CHANGELOG.md has one "## vX.Y.Z" section per release; the notes take the section for VERSION
(none found: a pointer to the changelog).
"""
import re
import sys


def section(text, title):
    m = re.search(r"^## %s\s*$\n(.*?)(?=^## |\Z)" % re.escape(title), text, re.S | re.M)
    return m.group(1).strip() if m else ""


def main():
    changelog, version, sums = sys.argv[1:4]
    devel = sys.argv[5] if len(sys.argv) > 5 and sys.argv[4] == "--devel" else None
    with open(changelog, encoding="utf-8") as f:
        text = f.read()
    new = section(text, version)
    with open(sums, encoding="utf-8") as f:
        checksums = f.read().strip()
    if devel:
        print("""**Development build of %s @ %s: not a release.** It has the changes below that are not
released yet, and has had less testing than a release.
""" % (version, devel[:7]))
        version = "development build"
    print("""**The Legend of Zelda: Twilight Princess HD, native PC port (Windows x86-64), %s**

This release contains **no game files, no game code, and no keys**. You must supply your own
legally dumped copy of *The Legend of Zelda: Twilight Princess HD* (**USA Rev 2 / title version 81**,
title ID `000500001019E500`):
- the game's folder with the v81 update merged in (`code/Zelda.rpx`, `content/`, `meta/`),
- Cemu's game folder (`mlc01/usr/title/00050000/1019e500`) with the update installed beside it
  (`mlc01/usr/title/0005000e/1019e500`; setup combines the two), or
- a Cemu `.wua` archive that contains the game and its update (no keys needed).

A disc image (`.wud`/`.wux`) alone is not enough: it holds the game without the update.

The installer translates and builds the executable locally on your machine from your dump.

**Install (Windows x86-64 portable release):**
1. Download `TwilightPrincessHD-%s-windows-x86_64.zip` and unzip it to a short path such as `C:\\Games\\TwilightPrincessHD` (avoid very deep paths so Windows `MAX_PATH` is not exceeded).
2. Run **`Twilight Princess HD.exe`** (if SmartScreen prompts, choose *More info* -> *Run anyway*).
3. Select your USA Rev 2 game dump; first-time setup compiles the local executable into the portable `data/` folder inside the unzipped directory (later starts launch the game directly; hold `Shift` while starting or pass `--setup` to re-run setup).

See the README for controls, environment switches, and current port status.

## What's new

%s

## Checksums (SHA-256)

```
%s
```
""" % (version, version, new or "See CHANGELOG.md.", checksums))


if __name__ == "__main__":
    main()
