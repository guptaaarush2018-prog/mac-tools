# mac-tools

Small, self-contained macOS utilities for monitoring, controlling, and automating your Mac.

The project contains four independent tools:

| Tool | Description |
|---|---|
| [`resmon.py`](#resmon) | Monitor CPU and memory, then cap, reprioritize, or suspend an app |
| [`netmon.py`](#netmon) | Monitor network usage, then cap or block an app's traffic |
| [`MacTask/`](MacTask) | Record and replay keyboard, mouse, scroll, and gesture input |
| [`Chord/`](Chord) | Bind keyboard shortcuts and multi-key chords to shell commands |

The Python tools use **only the Python standard library** — no `pip`, no third-party packages, and no setup required.

The Swift tools build into macOS menu bar apps without Xcode.

---

## resmon

A terminal dashboard for monitoring and controlling an application's CPU and memory usage.

`resmon` tracks the **entire process tree**, including helper processes. This is particularly useful for browsers and Electron apps where much of the actual resource usage lives in child processes.

### Quick start

```bash
./resmon.py
```

Or attach directly:

```bash
./resmon.py Chrome       # partial name or command line
./resmon.py 4213         # PID
./resmon.py --list       # plain process listing
```

**Requirements:** macOS + Python 3

No dependencies beyond the Python standard library.

### What it shows

- CPU usage for the entire process tree
- Memory usage
- Two-minute CPU and memory sparklines
- Live process list
- Current CPU cap
- Scheduling priority
- Background QoS state
- Real-time changes as you adjust the controls

### Controls

| Key | Action |
|---|---|
| `↓` / `↑` | Decrease / increase CPU cap by 10% |
| `-` / `+` | Decrease / increase CPU cap by 10% |
| `0` | Remove CPU cap |
| `[` / `]` | Lower / raise scheduling priority |
| `b` | Toggle background QoS |
| `Space` | Suspend / resume |
| `r` | Reset all adjustments |
| `q` | Quit and restore everything |

The first CPU-cap adjustment starts near the application's current CPU usage.

**100% CPU = one full CPU core.**

### How CPU limiting works

The CPU limiter uses `SIGSTOP` and `SIGCONT` to duty-cycle the entire process tree.

Rather than assuming that a 50% duty cycle produces exactly 50% CPU usage, `resmon` measures how much CPU time the process tree actually consumed and adjusts the next cycle accordingly.

Example measurements on a busy two-process workload:

```text
50% cap → ~51% CPU
25% cap → ~29% CPU
```

### Nice and background QoS

`resmon` also supports macOS's native scheduling controls.

**Nice** changes the process's scheduling priority.

**Background QoS** uses `taskpolicy -b` to deprioritize the application, including its disk and network activity.

Unlike suspending, these mechanisms do not freeze the application.

### Suspend

Suspending stops the process tree completely.

Applications that maintain network connections or depend on wall-clock time may notice the interruption. Browsers, builds, and similar workloads generally handle it without a problem.

### Cleanup

All changes are reverted when `resmon` exits.

This includes:

- CPU caps
- Suspension
- QoS changes
- Scheduling priority changes where permissions allow it

Cleanup also runs when exiting with `Ctrl-C`.

### macOS permissions

macOS allows a normal user to **increase** a process's niceness, but only root can lower it again.

As a result, lowering the priority with `]` can be a one-way change when running without `sudo`.

`resmon` warns when this happens and prints the command needed to restore the original priority.

For fully reversible priority changes, run:

```bash
sudo ./resmon.py ...
```

CPU limiting and suspension do not require root when targeting your own processes.

---

## netmon

A terminal dashboard for monitoring and controlling an application's network traffic.

`netmon` shows which processes and sockets are using bandwidth and lets you limit or completely block an application's network access.

### Quick start

```bash
./netmon.py
```

Or attach directly:

```bash
./netmon.py Chrome       # partial name or command line
./netmon.py 4213         # PID
./netmon.py --list       # plain process listing
```

Check the packet-filter and traffic-shaping setup:

```bash
sudo ./netmon.py --check
```

**Requirements:** macOS + Python 3

Monitoring works without `sudo`.

Network shaping requires root.

### What it shows

- Incoming bandwidth
- Outgoing bandwidth
- Two-minute traffic sparklines
- Running traffic totals
- Every socket held by the process tree
- Protocol
- Connection state
- Remote address
- Per-socket byte counters

Sockets are sorted by activity, making it easy to identify the connection responsible for a traffic spike.

### Loopback traffic

Loopback traffic is excluded by default.

Local traffic can be extremely noisy and can overwhelm the display without representing traffic actually leaving your machine.

Press `e` to include loopback traffic.

### Controls

| Key | Action |
|---|---|
| `↓` / `↑` | Decrease / increase bandwidth cap |
| `-` / `+` | Decrease / increase bandwidth cap |
| `0` | Remove bandwidth cap |
| `x` | Block network access |
| `e` | Toggle loopback traffic |
| `r` | Reset all adjustments |
| `q` | Quit and restore everything |

The first decrease starts near the application's current bandwidth usage.

### How bandwidth limiting works

`netmon` uses macOS's built-in networking tools:

| Tool | Purpose |
|---|---|
| `nettop` | Measure network activity |
| `netstat -anv` | Discover sockets and byte counters |
| `dummynet` | Shape traffic |
| `pf` | Route traffic through the shaper |

Network information is refreshed once per second.

The bandwidth cap uses two dummynet pipes:

- One for incoming traffic
- One for outgoing traffic

The pipes are configured to the selected bandwidth limit.

When you press `x`, the shaping rules are replaced with `block drop` rules, cutting the application off from the network.

### Why ports instead of PIDs?

macOS's packet filter cannot match traffic directly by process ID.

Instead, `netmon` identifies an application's active sockets and uses their local ports to build the firewall rules.

Every second it:

1. Finds the sockets belonging to the target process tree.
2. Extracts their local ports.
3. Rebuilds the pf rules.
4. Applies the updated rules.

This means a newly opened connection can remain unshaped for at most about one second.

There is also a limit of **200 sockets**.

If an application has more than 200 sockets, `netmon` shapes its 200 newest sockets and reports the limitation in the status line.

### What happens to your firewall?

`netmon` does **not** modify `/etc/pf.conf`.

When shaping is enabled, it:

1. Loads a generated copy of the current pf configuration with its own anchor references.
2. Enables pf with `pfctl -E`.
3. Places its rules inside a private pf anchor.
4. Creates the required dummynet pipes.
5. Removes the rules and pipes when you quit.
6. Releases its pf reference with `pfctl -X`.

It intentionally does not perform another full pf reload when exiting because pf reloads are the disruptive part.

The empty anchor names disappear on the next reboot.

### Important macOS caveat

The **initial pf reload can be disruptive**.

macOS services can dynamically add anchors to the active pf ruleset. Reloading `/etc/pf.conf` can remove those dynamically inserted anchors.

Before using network shaping, check the current setup:

```bash
sudo ./netmon.py --check
```

The check command exercises the complete shaping path and tears it down afterward, allowing you to verify that everything works before using the interactive dashboard.

### macOS permissions

Monitoring works as your normal user.

Network shaping requires root because `pfctl` needs access to `/dev/pf`.

Run:

```bash
sudo ./netmon.py
```

Without `sudo`, monitoring still works, but bandwidth caps and network blocking cannot be applied.

`netmon` reports this in the status line instead of pretending the operation succeeded.

---

## MacTask

[`MacTask/`](MacTask) is a small macOS input recorder inspired by TinyTask.

It can record and replay:

- Keyboard input
- Mouse movement
- Mouse clicks
- Scrolling
- Gestures

See [`MacTask/`](MacTask) for build and usage instructions.

---

## Chord

[`Chord/`](Chord) is a macOS menu bar utility for binding keyboard shortcuts to shell commands.

It supports:

- Single key combinations
- Multi-key chords
- Arbitrary shell commands
- Menu bar operation

See [`Chord/`](Chord) for build and usage instructions.

---

## Requirements

| Tool | Requirements |
|---|---|
| `resmon.py` | macOS + Python 3 |
| `netmon.py` | macOS + Python 3 |
| `MacTask` | macOS + Swift toolchain |
| `Chord` | macOS + Swift toolchain |

### Python tools

Both Python tools use only the standard library.

No third-party packages are required.

- No `pip`
- No Homebrew dependencies
- No virtual environment
- No setup script

### Swift tools

`MacTask` and `Chord` can be built without Xcode.

See the individual directories for build instructions.

---

## Design goals

`mac-tools` is intentionally small and self-contained.

The goal is to provide useful macOS utilities without introducing unnecessary infrastructure.

- **No third-party Python dependencies**
- **No background services**
- **No configuration database**
- **Use macOS-native mechanisms**
- **Make changes reversible**
- **Show what the tools are actually doing**
- **Keep everything usable from the terminal**
- **Keep each tool independent**

Each utility is designed to solve a specific problem without becoming a larger framework.
