"""The guest functions the runtime names (f_X, f_X_orig), for the weak stubs of the ones a game's code does not define
(recomp.py write_runtime_ref_stubs, stubgen.py).

The runtime still carries code written for The Wind Waker HD; it names that game's functions in its sources, and
builds more names with macros (f_##addr##_orig) from the Wind Waker hook lists. In a source tree they are read from
there (runtime/src, tools/recomp/ww_reference); a release has neither, so tools/release/package.py writes them into
tools/recomp/runtime_refs.txt (one name per line: XXXXXXXX or XXXXXXXX_orig), which is read instead.
"""
import glob
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
LIST = os.path.join(HERE, "runtime_refs.txt")


def scan(root=ROOT):
    """{(address, is _orig)} from the sources of a source tree; None without them."""
    src = os.path.join(root, "runtime", "src")
    if not os.path.isdir(src):
        return None
    pat = re.compile(r"\bf_([0-9A-F]{8})(_orig)?\b")
    refs = set()
    for ext in ("c", "cpp", "h", "mm"):
        for path in glob.glob(os.path.join(glob.escape(src), "**", "*." + ext), recursive=True):
            with open(path, encoding="utf-8", errors="replace") as f:
                refs.update((int(m[0], 16), bool(m[1])) for m in pat.findall(f.read()))
    for path in glob.glob(os.path.join(glob.escape(root), "tools", "recomp", "ww_reference", "*hooks*.txt")):
        with open(path, encoding="utf-8") as f:
            for line in f:
                text = line.split("#")[0].strip().lstrip("@")
                if re.fullmatch(r"[0-9A-Fa-f]{8}", text):
                    refs.update({(int(text, 16), True), (int(text, 16), False)})
    return refs


def pairs():
    """The source tree's references, else the shipped list (a release), else none."""
    refs = scan()
    if refs is not None:
        return refs
    refs = set()
    try:
        with open(LIST, encoding="utf-8") as f:
            for line in f:
                m = re.fullmatch(r"([0-9A-F]{8})(_orig)?", line.strip())
                if m:
                    refs.add((int(m[1], 16), bool(m[2])))
    except OSError:
        pass
    return refs


def write(path, refs):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        for a, orig in sorted(refs):
            f.write("%08X%s\n" % (a, "_orig" if orig else ""))
