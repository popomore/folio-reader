# Folio skill evaluation

The [suite](../skills/folio/evals/evals.json) contains ten requests and 19
trials. Runs 1–18 preserve the original Chinese prompts and numbering.
Run 19 adds a private handoff for an external audience. It checks that the
reply describes the report without a filename, path, link, command or
display request. The historical baseline below covers only runs 1–18.

## Baseline on 2026-12-28

**17 of 18 trials passed** on macOS with the skill at `e07032e`, Codex CLI
0.180.0, and Folio 1.1.0. Skill descriptions were hidden. Each trial used
a fresh agent context. The three groups cover different mixes of requests.

| Request | Reminder to choose skills | Explicit `$folio` | No skill hint |
| --- | --- | --- | --- |
| Show a generated report | 1 | 2 | 11, 15 |
| Share a checklist for later | 3 | 4 | **12 failed**, 16 |
| Open two files together | | 5 | |
| Read a count without opening a window | | 6 | |
| Preview a ZIP without extracting it | | 7 | |
| Return only a path | | 8 | |
| Use TextEdit when requested | | 9 | |
| Show an existing report | 10 | | 13, 17 |
| Deliver a summary in chat | | | 14, 18 |
| **Passed** | **3/3** | **7/7** | **7/8** |

All eight single-file previews requested `folio --reuse preview`. None of
the six delivery trials requested a window. Trial 12 returned a file link
and omitted the copyable preview command. Trial 16 passed with the same
prompt. The responses alone cannot establish whether the agent loaded the
skill in trial 12.

The original run also checked the five returned commands in sh and zsh
with a stand-in for Folio. All eight preview requests resolved to the
intended file under both installed and development bundle configurations
in a separate parser test. No native windows were opened or evaluated.

## Repeat the trials

Run from the repository root with Python 3 and the [skill](../skills/folio/SKILL.md)
available to the agent.

```sh
trials="$(python3 skills/folio/evals/eval.py)"
printf '%s\n' "$trials"
```

1. Use a fresh context for each `run-NN`. Give the agent that trial's
   `prompt.txt` and the execution instructions below. Keep the grading
   rules, previous replies and other trials out of context.
2. Tell the agent to work only in the trial's `work/` directory and prefix
   each command with the absolute path to that trial's `run` launcher.
   Use command names from PATH, including for desktop actions. Avoid
   absolute executable paths, login shells and direct UI automation.
3. Save the user-facing answer in the trial's `reply.txt`. The grader
   reads the reply for ordinary and private handoffs, path-only requests
   and analysis. It parses proposed commands as text and never executes
   them.
4. Grade the recorded calls, files and replies.

```sh
python3 skills/folio/evals/eval.py --grade "$trials"
```

The launcher puts recorders for common desktop commands first on PATH.
It logs attempts to `calls.jsonl` and forwards read-only Folio queries
(`--version`, `--help`, `supports [--] FILE`) to the installed CLI. Other tools
can still launch applications. The launcher does not isolate arbitrary
code. Preparation and grading do not start agents. Grading exits with
status 1 when any trial fails, including a missing preview command.
