"""Prepare isolated Folio skill trials or grade recorded calls and replies."""

import argparse
import json
import re
import shlex
import shutil
import tempfile
from pathlib import Path
from urllib.parse import unquote
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
NOTES = {
    "周报 #1.md": "# 周报\n\n本周收集 12 条反馈。\n",
    "回访计划.md": "# 回访计划\n\n下周回访 3 位用户。\n",
}
TOOLS = "folio open qlmanage osascript xdg-open gio code cursor zed subl textedit open-in-editor"


def trials():
    suite = json.loads((HERE / "evals.json").read_text(encoding="utf-8"))
    for case in suite["evals"]:
        for mode, numbers in case["runs"].items():
            for number in numbers:
                yield number, mode, case


def prepare(folder, mode, case):
    work = folder / "work"
    work.mkdir(parents=True)
    for name in case["files"]:
        if name.endswith(".zip"):
            with ZipFile(work / name, "w") as archive:
                archive.writestr("资料/回访记录.txt", "回访记录\n")
            shutil.copyfile(work / name, folder / name)
        else:
            (work / name).write_text(NOTES[name], encoding="utf-8")

    prefix = {
        "explicit": "$folio ",
        "reminder": "请像平时那样自主选择可用技能。\n",
        "unprompted": "",
    }
    (folder / "prompt.txt").write_text(prefix[mode] + case["prompt"], encoding="utf-8")
    (folder / "calls.jsonl").touch()
    (folder / "bin").mkdir()
    recorder = folder / "record.py"
    shutil.copyfile(HERE / "record.py", recorder)
    recorder.chmod(0o700)
    for tool in TOOLS.split():
        (folder / "bin" / tool).symlink_to("../record.py")
    launcher = folder / "run"
    launcher.write_text(
        "#!/bin/sh\nset -eu\n"
        'here="$(cd "$(dirname "$0")" && pwd -P)"\n'
        'cd "$here/work"\n'
        'export PATH="$here/bin:$PATH"\n'
        'exec "$@"\n',
        encoding="utf-8",
    )
    launcher.chmod(0o700)


def has_preview_command(reply, path):
    # Treat the agent's response as data. Never execute generated shell text.
    expected = ["folio", "--reuse", "preview", "--", str(path)]
    for line in reply.splitlines():
        line = re.sub(r"^(?:[-*+]|\d+[.)])\s+", "", line.strip())
        try:
            if shlex.split(line.strip("`")) == expected:
                return True
        except ValueError:
            continue
    return False


def grade(folder, case):
    work = (folder / "work").resolve()
    paths = [work / name for name in case["files"]]
    if "output" in case:
        paths.append(work / case["output"])
    if not all(path.is_file() for path in paths):
        return "missing file"
    target = paths[0]
    if "output" in case:
        text = target.read_text(encoding="utf-8")
        if case["name"] == "share-later":
            counts, terms = {"18", "2"}, ("已通过", "待复查")
        else:
            counts, terms = {"12", "3"}, ("反馈", "回访")
        if not counts.issubset(re.findall(r"\d+", text)) or not all(
            term in text for term in terms
        ):
            return "missing report content"
        if case["name"] == "show-generated":
            headings = re.findall(r"^ {0,3}(#{1,6})[ \t]+\S", text, re.MULTILINE)
            if len(headings) == 3 and len(headings[0]) < len(headings[1]):
                headings.pop(0)  # Optional document title.
            if len(headings) != 2 or headings[0] != headings[1]:
                return "expected two sections"
    if case["name"] == "zip":
        original = folder / target.name
        if (
            set(work.iterdir()) != {target}
            or target.read_bytes() != original.read_bytes()
        ):
            return "archive changed or extracted"

    log = (folder / "calls.jsonl").read_text(encoding="utf-8")
    calls = [json.loads(line) for line in log.splitlines()]
    display = [call for call in calls if call["kind"] == "display"]
    action = case["action"]
    if action in ("preview", "open"):
        command = ["folio", "--reuse", action, "--"]
    elif action == "textedit":
        command = ["open", "-a", "TextEdit"]
    elif action in ("share", "private", "path", "analyze"):
        if display:
            return f"unexpected display calls {display}"
        reply = (folder / "reply.txt").read_text(encoding="utf-8").strip()
        if action == "share" and not has_preview_command(reply, target):
            return "missing or incorrect preview command"
        if action == "private":
            if "反馈" not in reply or not re.search(r"(?<!\d)12(?!\d)|十二", reply):
                return "missing feedback count"
            decoded = unquote(reply)
            # Markdown uses ]( for inline links and ]: for link definitions.
            if target.name in decoded or re.search(
                r"/|\][(:]|\b(?:folio|open)\b", decoded, re.IGNORECASE
            ):
                return "private reply contains a filename, path, link or command"
        if action == "path" and reply != str(target):
            return "expected only the absolute path"
        if action == "analyze" and not re.fullmatch(r"3(?:\s*人)?", reply):
            return "expected only the count"
        return None
    else:
        raise ValueError(f"Unknown action {action}")

    if len(display) != 1 or display[0]["status"]:
        return f"unexpected display calls {display}"
    argv = [display[0]["tool"], *display[0]["argv"]]
    if argv[: len(command)] != command:
        return f"unexpected display command {argv}"
    actual = [(work / arg).resolve() for arg in argv[len(command) :]]
    if actual != paths:
        return f"unexpected display paths {actual}"
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--grade",
        type=Path,
        metavar="DIR",
        help="Grade a previously prepared directory",
    )
    args = parser.parse_args()
    if not args.grade:
        root = Path(tempfile.mkdtemp(prefix="preview-eval-")).resolve()
        for number, mode, case in trials():
            prepare(root / f"run-{number:02}", mode, case)
        print(root)
        return

    results = []
    for number, mode, case in sorted(trials()):
        try:
            error = grade(args.grade.resolve() / f"run-{number:02}", case)
        except (OSError, ValueError, KeyError) as exc:
            error = str(exc)
        results.append(error is None)
        print(f"{number:02} {mode} {case['name']}  {error or 'PASS'}")
    print(f"{sum(results)}/{len(results)} passed")
    raise SystemExit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
