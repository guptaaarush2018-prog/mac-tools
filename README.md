# mac-tools

A handful of small Mac utilities I wrote because I wanted them and didn't want to install something huge to get them.

| Tool | What it's for |
|---|---|
| [`resmon.py`](#resmon) | See what an app is doing to your CPU and memory, then slow it down or pause it |
| [`netmon.py`](#netmon) | See what an app is sending and receiving, then limit it or cut it off |
| [`memsweep.py`](#memsweep) | Find wasted memory (leftover dev processes, idle servers, swap-heavy apps) and get it back |
| [`Gauge/`](Gauge) | Menu bar CPU and memory monitor showing the top processes |
| [`Skyline/`](Skyline) | Live pixel-art city wallpaper that reacts to memory, CPU and the weather (~21 MB) |
| [`TossFX/`](TossFX) | Throws a file's icon into a trash can or a bonfire when you delete it |
| [`Neon/`](Neon) | Skyline Neon theme for VS Code, Terminal.app and the zsh prompt |
| [`MacTask`](MacTask) | Record your mouse and keyboard, then play it back |
| [`Chord`](Chord) | Run any shell command from a keyboard shortcut |

The Python tools need only Python 3, with nothing to `pip install`. The Swift apps build without Xcode, using the Swift command line tools.

```bash
git clone https://github.com/guptaaarush2018-prog/mac-tools.git
cd mac-tools
```

## resmon

```bash
./resmon.py            # pick an app from a list
./resmon.py Chrome     # or go straight to one, by name or PID
./resmon.py --list     # just print the processes
```

It watches the app along with all its helper processes, which matters for browsers, where the helpers do most of the work.

| Key | Action |
|---|---|
| `↓` `↑` or `-` `+` | Lower or raise the CPU cap by 10% |
| `0` | Remove the cap |
| `[` `]` | Lower or raise priority |
| `b` | Background mode |
| `Space` | Pause or resume |
| `r` | Reset everything |
| `q` | Quit and undo your changes |

100% means one full CPU core. The cap works by pausing and resuming the app many times a second, then checking how much CPU it really used and correcting. On a busy two-process test, a 50% cap came out around 51% and a 25% cap around 29%.

One catch: macOS lets you lower an app's priority as a normal user, but only root can raise it again. If you plan to play with `[` and `]`, run it with `sudo`. resmon warns you if you get stuck.

## netmon

```bash
./netmon.py Chrome          # watch only
sudo ./netmon.py Chrome     # watch and limit
sudo ./netmon.py --check    # test that limiting works on your Mac
./netmon.py --list         # just print the top network users
./netmon.py --all-interfaces Chrome   # include loopback traffic from the start
```

You get live traffic in and out, plus every open connection sorted by how busy it is.

| Key | Action |
|---|---|
| `↓` `↑` or `-` `+` | Lower or raise the bandwidth cap |
| `0` | Remove the cap |
| `x` | Block the app's network access |
| `e` | Include local (loopback) traffic |
| `r` | Reset everything |
| `q` | Quit and undo your changes |

**Before you limit anything, run `--check`.** Limiting uses macOS's built-in firewall, `pf`, and switching it on reloads the active rules. That can drop rules other macOS services added while running. netmon never edits `/etc/pf.conf`, and it removes its own rules when you quit.

The firewall can't match by app, so netmon finds the app's ports every second and limits those. A brand new connection can slip through for about a second, and only the newest 200 connections are covered.

## memsweep

The routine cleanup for a 16 GB Mac. [memguard](../memguard) steps in when macOS is about to run out of memory. memsweep is what you run before that: it shows where your memory went and what you can safely get back.

```bash
./memsweep.py            # report, then pick what to clean
./memsweep.py --report   # report only
./memsweep.py --auto     # clean only the "safe" items, no questions (for cron/launchd)
./memsweep.py --json     # findings as JSON
```

| Finding | What it is | Cleaned |
|---|---|---|
| **Leftover** | A dev process whose parent died: a `node`/`python` dev server, watcher, or headless Chrome for Testing that nothing is using any more | ✓ safe (also by `--auto`) |
| **Idle server** | A local dev server on a port that has used no CPU and has been up for over 30 minutes | asks |
| **Ollama model** | A model still loaded in RAM | asks (`ollama stop`) |
| **Restart** | An app holding 1 GB or more in swap/compression (footprint minus resident memory). After a memory crunch, swap stays full until those apps restart | asks; normal Quit, then reopen |

What it never touches: other users' processes, launchd agents, the app in front, and its own terminal and that terminal's parents. An app you're using shows up as **you**: memsweep tells you what restarting it would give back, and you do it yourself.

Tests (one starts and stops a real orphaned `node` process): `python3 test_memsweep.py`.

## Gauge

[`Gauge/`](Gauge) is a menu bar app showing CPU and memory use, like `CPU 17%  MEM 13.1G`. Click it to see the top processes by CPU and by memory, grouped by app, with quit and force-quit options.

```bash
cd Gauge && ./build.sh --login --run   # build, start at login, launch
```

## Skyline

[`Skyline/`](Skyline) is a live pixel-art city for your desktop. The sky follows the clock and a stickman runs across the rooftops. The city reacts to your Mac: smog builds as swap fills, the city gets busier with CPU load, and the sky shows the real weather. It scrolls smoothly at 60 fps and uses about 21 MB and 4–5% of one core.

```bash
cd Skyline && ./build.sh --login --run   # build, start at login, launch
```

[`Neon/`](Neon) is a matching theme for VS Code, Terminal.app and the zsh prompt: `cd Neon && ./install.sh` (add `--uninstall` to remove it).

## TossFX

[`TossFX/`](TossFX) is a menu bar app that plays a short animation when you delete a file: its icon flies from your mouse into a trash can or a bonfire. It never touches the files themselves, and it needs no permissions.

```bash
cd TossFX && scripts/build-app.sh && open build/TossFX.app
```

## MacTask and Chord

```bash
cd MacTask && ./build.sh --run
cd Chord && ./build.sh --run
```

Both need Accessibility permission, and they'll open the right settings page the first time. Each has its own guide: [MacTask](MacTask/README.md), [Chord](Chord/README.md).

## Systems & OS Engineering Highlights

Most of these tools talk to macOS directly rather than through a library, so here is what each one actually calls.

resmon caps CPU by sending `SIGSTOP` and `SIGCONT` to the whole process tree in a 0.2 second duty cycle, then reads back how much CPU time the tree really used and corrects. Priority goes through `renice` and background mode through `taskpolicy`. macOS `renice` exits 0 even when it quietly refuses a change, so resmon reads the new value back from `ps` instead of trusting the exit code. On quit it sends a final `SIGCONT` and restores priority and QoS.

netmon gets per-process byte counts from `nettop` in delta mode and the open connections from one `netstat -anv` pass. It runs `nettop` on a pty, because into a pipe it block-buffers, and wraps it in a small shell that watches netmon's pid, so `nettop` goes away even if netmon is killed hard. Limits use dummynet pipes (`dnctl`) and rules in a private `pf` anchor. It enables `pf` with a reference token (`pfctl -E`), releases that token on exit (`pfctl -X`), and never writes to `/etc`.

memsweep and Gauge read per-process CPU time and memory footprint from `proc_pid_rusage`, which gives the same footprint number Activity Monitor shows. memsweep calls it through `ctypes` from `libproc.dylib`, so it still needs nothing beyond Python 3; Gauge uses it for your own processes and falls back to `ps` for system ones. System totals come from `sysctl` (`vm.swapusage`, `kern.memorystatus_vm_pressure_level`, `hw.memsize`), and Gauge also uses the Mach `host_statistics` calls for CPU load and VM page counts. memsweep only calls a process leftover when it belongs to you, has been reparented to pid 1 and isn't a launchd agent. It stops the tree with `SIGTERM`, waits up to 5 seconds, then sends `SIGKILL` to anything still running.

MacTask and Chord both use a session-wide `CGEventTap` and turn it back on when macOS disables it. MacTask can replay events into an app in the background with `postToPid`, using positions relative to the window and two private functions it looks up with `dlsym` (`CGEventSetWindowLocation` and `_AXUIElementGetWindow`). Chord watches its config folder with a `DispatchSource` file-system source and reloads once per save, since one save can fire several events.

Skyline draws into a borderless window at the desktop window level, above the wallpaper and below the icons, and animates from a `CADisplayLink`. Every 3 seconds it reads swap use, memory pressure and CPU load with the same `sysctl` and Mach calls as Gauge. Gauge and Skyline start at login through a plist in `~/Library/LaunchAgents`.
