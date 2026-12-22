# README check, 2026-12-22

Compared `README.md` (as it sits in the working tree, with its uncommitted edits) against each tool's `--help` or source. Nothing was built and no Swift app was run.

| Tool | Result |
|---|---|
| `resmon.py` | Matches. `--list` and the `target` argument exist. Keys `q 0 [ ] b Space r` and up/down/`-`/`+` are all handled. Extra keys not in the README: left/right arrows, `k`/`j`, and `=` also change the cap. |
| `netmon.py` | Matches. `--list`, `--check` and `--all-interfaces` exist, and keys `0 x e r q` are handled. Same extra keys as resmon (arrows, `k`/`j`, `=`). |
| `memsweep.py` | Matches. `--report`, `--auto` and `--json` exist. The idle-server threshold (30 min) and restart threshold (1 GB) match the code. The README's `../memguard` link resolves to a sibling folder outside this repo. |
| `Gauge/` | Matches. `build.sh` takes `--run` and `--login`. |
| `Skyline/` | Matches. `build.sh` takes `--run` and `--login`. Also has `build-saver.sh`, which the README doesn't mention. |
| `Neon/` | Matches for `./install.sh`. The script also supports `--uninstall`, which the README doesn't mention. |
| `MacTask` | Matches. `build.sh` takes `--run` only. The README links `MacTask/README.md`, which is itself uncommitted. |
| `Chord` | Matches. `build.sh` takes `--run` only, and `Chord/README.md` exists. |

## Proposed edits to README.md (not applied, the file already has uncommitted changes)

1. Add `./install.sh --uninstall` to the Neon line.
2. Mention that `k`/`j`/`=` and the left/right arrows also adjust the cap in resmon and netmon, or leave as is.
3. Mention `Skyline/build-saver.sh`, or leave as is.
4. The memsweep line "one starts and stops a real orphaned `node` process" is accurate: `RealOrphan` spawns its own uniquely marked `node` and stops only that one.
5. Repo hygiene: `memsweep.py` and `test_memsweep.py` are untracked, so a fresh clone won't have the tool the README documents. They need to be committed by their owner.

## Test run 2026-12-22

`python3 -m pytest -q test_memsweep.py`: **13 passed, 3 subtests passed**, 3.45 s, 0 failures.

Before running, I read the file. All classes use fake `Proc` lists except `RealOrphan.test_find_and_stop`. That test starts its own `node` with a unique marker, runs a real `survey()` (read-only), and calls `apply()` only on the finding containing that pid, with a `finally` that kills only that pid. It touches no other process, so I ran it.
