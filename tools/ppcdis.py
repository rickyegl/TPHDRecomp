#!/usr/bin/env python3
"""Disassemble the game's .text: ppcdis.py ADDR [COUNT]

Calls into import slots are named from build/gen/imports.json (recomp.py) when it exists.
"""
import json
import os
import re
import sys
sys.path.insert(0, os.path.dirname(__file__))
from rpx import Rpx
import capstone

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
_rpx = None
_imports = None


def import_names():
    global _imports
    if _imports is None:
        _imports = {}
        p = os.path.join(ROOT, "build", "gen", "imports.json")
        if os.path.exists(p):
            for i in json.load(open(p)):
                _imports[i["slot"]] = "%s.%s" % (i["lib"], i["name"])
    return _imports


def dis(addr, count=32, path=os.path.join(ROOT, "game", "code", "Zelda.rpx")):
    global _rpx
    _rpx = _rpx or Rpx(path)
    t = _rpx.by_name[".text"]
    md = capstone.Cs(capstone.CS_ARCH_PPC, capstone.CS_MODE_32 | capstone.CS_MODE_BIG_ENDIAN | capstone.CS_MODE_PS)
    o = addr - t.addr
    out = []
    names = import_names()
    for k in range(count):
        chunk = t.data[o + 4*k:o + 4*k + 4]
        ins = next(md.disasm(chunk, addr + 4*k), None)
        text = "%s %s" % (ins.mnemonic, ins.op_str) if ins else "??"
        m = re.match(r"bl 0x([0-9a-f]+)", text)
        if m and int(m.group(1), 16) in names:
            text += "   ; " + names[int(m.group(1), 16)]
        out.append("%08x: %s  %s" % (addr + 4*k, chunk.hex(), text))
    return "\n".join(out)


if __name__ == "__main__":
    print(dis(int(sys.argv[1], 16), int(sys.argv[2], 0) if len(sys.argv) > 2 else 32))
