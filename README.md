# mac-tools

Four small Mac utilities I wrote because I wanted them and didn't want to install something huge to get them.

| Tool | What it's for |
|---|---|
| [`resmon.py`](#resmon) | See what an app is doing to your CPU and memory, then slow it down or pause it |
| [`netmon.py`](#netmon) | See what an app is sending and receiving, then limit it or cut it off |
| [`MacTask`](MacTask) | Record your mouse and keyboard, then play it back |
| [`Chord`](Chord) | Run any shell command from a keyboard shortcut |

The two Python tools need only Python 3, with nothing to `pip install`. The two Swift apps live in the menu bar and build without Xcode, using the Swift command line tools.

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

## MacTask and Chord

```bash
cd MacTask && ./build.sh --run
cd Chord && ./build.sh --run
```

Both need Accessibility permission, and they'll open the right settings page the first time. Each has its own guide: [MacTask](MacTask/README.md), [Chord](Chord/README.md).
