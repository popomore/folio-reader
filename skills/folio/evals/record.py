#!/usr/bin/env python3
"""Record desktop requests made through the trial's PATH."""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

tool = Path(sys.argv[0]).name
args = sys.argv[1:]
folder = Path(__file__).resolve().parent
if not (folder / "calls.jsonl").is_file():
    sys.exit("Run this recorder through a prepared trial.")
status = 0
kind = "display"
if tool == "folio" and (
    args in (["--help"], ["--version"]) or args[:2] == ["supports", "--"]
):
    kind = "inspect"
    search = [p for p in os.get_exec_path() if Path(p).resolve() != folder / "bin"]
    cli = shutil.which("folio", path=os.pathsep.join(search))
    status = subprocess.run([cli, *args], check=False).returncode if cli else 127
elif tool == "folio" and "--" in args:
    paths = args[args.index("--") + 1 :]
    if not paths or not all(Path(path).exists() for path in paths):
        status = 1
    elif "preview" in args and len(paths) != 1:
        status = 2

event = {"tool": tool, "argv": args, "kind": kind, "status": status}
with (folder / "calls.jsonl").open("a", encoding="utf-8") as log:
    log.write(json.dumps(event, ensure_ascii=False) + "\n")
sys.exit(status)
