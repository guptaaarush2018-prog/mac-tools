mac-tools

Four small, self-contained macOS tools.

Python tools — standard library only. No installs, no dependencies.

Swift tools — build into menu bar apps with a single script. No Xcode required.

Tool	Description
resmon.py	Monitor an app's CPU and memory, then cap, reprioritize, or suspend it
netmon.py	Monitor an app's network usage and optionally cap or block it
MacTask/	TinyTask-style input recorder for keyboard, mouse, scroll, and gestures
Chord/	Bind key combinations, including multi-key chords, to shell commands
resmon

A terminal dashboard for watching an application's CPU and memory usage in real time — and changing how much of those resources it gets.

It tracks the entire process tree, so browser and Electron helper processes are included.

Quick start
./resmon.py


Pick an application from the top resource users, or attach directly:

./resmon.py Chrome       # partial name or command line
./resmon.py 4213         # PID
./resmon.py --list       # plain listing, no TUI


Requirements: Python 3. Standard library only.

What it shows

CPU and memory usage for the entire process tree

Two-minute CPU and memory sparklines

Live process list

Current CPU cap, niceness, and QoS settings

Real-time changes as you adjust the controls

Controls
Key	Action
↓ / ↑ or - / +	Decrease / increase CPU cap by 10%
0	Remove CPU cap
[ / ]	Lower / raise scheduling priority
b	Toggle background QoS
Space	Suspend / resume
r	Reset all adjustments
q	Quit and restore everything

The first CPU-cap adjustment starts near the application's current CPU usage.

100% = one full CPU core.

How the controls work
CPU cap

The CPU limiter uses SIGSTOP / SIGCONT to duty-cycle the entire process tree.

Instead of blindly assuming that a 50% duty cycle produces 50% CPU usage, resmon measures the CPU time actually consumed during each cycle and adjusts the next one accordingly.

Example measurements on a busy two-process workload:

50% cap → ~51% CPU

25% cap → ~29% CPU

Nice and background QoS

These use macOS's native scheduling mechanisms.

They don't freeze the application — they simply give it less scheduling priority.

Suspend

Suspending stops the process tree completely.

Apps that maintain network connections or depend on wall-clock time may notice the interruption. Browsers and build processes generally handle it fine.

Cleanup

Adjustments are automatically reverted when resmon exits, including on Ctrl-C or a crash.

macOS permissions

macOS allows any user to increase a process's niceness, but only root can decrease it again.

That means ] can be a one-way change when running without sudo.

resmon warns when this happens and prints the exact command needed to undo it:

sudo renice ...


If you want priority changes to be fully reversible, run:

sudo ./resmon.py ...


CPU limiting and suspending don't require root for your own processes.

netmon

A terminal dashboard for watching an application's network usage and controlling how much bandwidth it can use.

It answers questions like:

Which application is using my network?

and:

Can I slow it down without closing it?

Quick start
./netmon.py


Or attach directly:

./netmon.py Chrome       # partial name or command line
./netmon.py 4213         # PID
./netmon.py --list       # plain listing, no TUI


Check the packet-filter and traffic-shaping setup:

sudo ./netmon.py --check


Requirements: Python 3. Standard library only.

What it shows

Incoming and outgoing bandwidth

Two-minute traffic sparklines

Running totals since attachment

Every socket held by the process tree

Protocol and connection state

Remote addresses

Per-socket byte counters

Sockets are sorted by activity, making it easy to find the connection responsible for a spike.

Loopback traffic is excluded by default because it can overwhelm the display without representing traffic leaving your machine.

Press e to include it.

Controls
Key	Action
↓ / ↑ or - / +	Decrease / increase bandwidth cap
0	Remove bandwidth cap
x	Block the app's network access
e	Toggle loopback traffic
r	Reset all adjustments
q	Quit and restore everything

The first decrease starts near the application's current bandwidth usage.

How bandwidth limiting works

netmon uses macOS's built-in networking tools:

nettop — bandwidth measurements

netstat -anv — active sockets and byte counters

dummynet — traffic shaping

pf — routing traffic through the shaper

Both monitoring sources are refreshed once per second.

The bandwidth cap uses two dummynet pipes — one for each direction — configured to the selected rate.

x replaces those rules with block drop, cutting the application off from the network.

Why ports instead of PIDs?

macOS's packet filter cannot match network traffic directly by process ID.

Instead, netmon:

Finds the sockets currently owned by the target process tree.

Extracts their local ports.

Builds pf rules for those ports.

Rebuilds the rules every second.

As a result, a newly opened connection can go unshaped for at most about one second.

There is also a 200-socket limit. If an application has more than 200 sockets, netmon shapes its 200 newest sockets and reports that limitation in the status line.

Firewall and pf behavior

netmon does not modify /etc/pf.conf.

When shaping is enabled, it:

Loads a generated copy of the current /etc/pf.conf with its own anchor references.

Enables pf with pfctl -E.

Places its rules and dummynet configuration inside a private anchor.

Removes the rules and pipes when you quit.

Releases its pf reference with pfctl -X.

It intentionally does not perform a second full pf reload when exiting, because reloads are the disruptive part.

The empty anchor names disappear on the next boot.

The important caveat

The first pf reload can be disruptive.

macOS system services can dynamically add anchors to the active pf ruleset. Reloading /etc/pf.conf can remove those dynamically inserted anchors.

Before using the dashboard, you can inspect the current setup and exercise the complete shaping path with:

sudo ./netmon.py --check


This lets you verify that everything works before using the interactive controls.

macOS permissions

Monitoring works as your normal user.

Network shaping requires root because pfctl needs access to /dev/pf.

Run:

sudo ./netmon.py


Without sudo, monitoring still works, but bandwidth caps and network blocking will not be applied. netmon reports this in the status line instead of pretending the change succeeded.

MacTask

MacTask/ is a small macOS input recorder inspired by TinyTask.

It records and replays:

Keyboard input

Mouse movement and clicks

Scrolling

Gestures

See MacTask/ for build and usage instructions.

Chord

Chord/ is a macOS menu bar utility for binding keyboard shortcuts to shell commands.

It supports:

Single key combinations

Multi-key chords

Arbitrary shell commands

Menu bar operation

See Chord/ for build and usage instructions.

Requirements
Tool	Requirements
resmon.py	macOS + Python 3
netmon.py	macOS + Python 3 + sudo for shaping
MacTask	macOS + Swift toolchain
Chord	macOS + Swift toolchain

The Python tools use only the Python standard library.

No pip install, Homebrew packages, or third-party Python dependencies are required.

The Swift tools can be built without Xcode.

Design goals

These tools are intentionally small and self-contained.

No Python dependencies

No background services

No configuration database

Use macOS-native mechanisms where possible

Make changes reversible

Show what the tool is actually doing

Keep the tools useful from a terminal

Each tool is designed to do one thing without turning into a larger framework.
