# mac-tools

Four small macOS tools, each self-contained. The two Python ones are stdlib-only —
no installs, no dependencies. The two Swift ones build to a menu bar app with one
script and no Xcode.

| Tool | What it is |
|---|---|
| [`resmon.py`](#resmon--cpu-memory-and-the-knobs-for-them) | Watch an app's CPU and memory, and cap, nice, or suspend it while you watch |
| [`netmon.py`](#netmon--bandwidth-and-the-knobs-for-it) | The same for the network: what an app is pulling down, and a cap on it |
| [`MacTask/`](MacTask) | TinyTask-style input recorder — records and replays keyboard, mouse, scroll and gestures |
| [`Chord/`](Chord) | Bind any key combination, including multi-key chords, to any shell command |

## resmon — CPU, memory, and the knobs for them

A one-file terminal dashboard for macOS that shows what an application actually
costs — and lets you change it while you watch. Useful for answering "is this
app the reason my machine is hot?" and "does it still feel fine at half the
CPU?" without leaving the keyboard.

```
./resmon.py                # pick from the top resource users
./resmon.py Chrome         # attach by (partial) name or command line
./resmon.py 4213           # attach by pid
./resmon.py --list         # plain listing, no TUI
```

Python 3 standard library only — no installs, no dependencies.

### What it shows

CPU and memory for the whole process tree (an app plus its helpers, which is
where browsers and Electron apps hide their cost), with sparklines over the
last two minutes, a live process list, and the current setting of every knob.

### Keys

| key | effect |
| --- | --- |
| `↓` / `↑` (or `-` / `+`) | CPU cap down / up in 10% steps — the first press starts at what the app is using right now. 100% = one full core |
| `0` | remove the cap |
| `[` / `]` | scheduling priority: lower / higher niceness |
| `b` | toggle background QoS (`taskpolicy -b`), which also de-prioritizes disk and network |
| `space` | suspend / resume |
| `r` | reset every adjustment |
| `q` | quit — uncaps, resumes, restores QoS and nice |

### How the knobs work

- **CPU cap** duty-cycles `SIGSTOP`/`SIGCONT` over the process tree. Open-loop
  duty cycling is wildly inaccurate because signal delivery isn't free, so each
  cycle measures the CPU time the tree really consumed and corrects the next
  slice. Measured on a busy two-process load: a 50% cap lands at 51%, a 25% cap
  at 29%.
- **Nice** and **background QoS** are the polite, native mechanisms — no
  freezing, just less scheduler attention.
- **Suspend** is a full stop. Apps that hold network connections or watch the
  clock may notice; a browser tab or a build usually doesn't.

Everything is reverted on exit, including after a crash or `Ctrl-C`.

### The one macOS caveat

macOS lets any user *raise* a process's niceness but only root can lower it
again. So `]` is a one-way door without `sudo`: resmon says so when you press
it, and on exit prints the exact `sudo renice` command to undo it. Run
`sudo ./resmon.py …` if you want priority changes to be reversible.

Capping and suspending have no such limit — they work fine as your own user,
for your own processes.

---

## netmon — bandwidth and the knobs for it

resmon answers "what is burning my CPU". netmon answers the other half of a slow,
hot, or metered machine: what is on the network, and can it be made to use less.

```
./netmon.py                # pick from the top network users
./netmon.py Chrome         # attach by (partial) name or command line
./netmon.py 4213           # attach by pid
./netmon.py --list         # plain listing, no TUI
sudo ./netmon.py --check   # verify the pf/dummynet plumbing, then exit
```

Python 3 standard library only.

### What it shows

Bytes in and out for the whole process tree, with sparklines over the last two
minutes and a running total since you attached — then every socket the tree holds
open, with its protocol, state, remote address, and its own byte counters. Sorted
by the busiest, so the reason for a spike is usually the first row.

Loopback traffic is excluded by default. It is enormous — mDNSResponder alone moves
hundreds of megabytes that never touch the network you pay for — and it drowns out
everything real. Press `e` to include it.

### Keys

| key | effect |
| --- | --- |
| `↓` / `↑` (or `-` / `+`) | bandwidth cap down / up a step — the first press down starts near what the app is using right now |
| `0` | remove the cap |
| `x` | cut the app off the network entirely |
| `e` | scope: external interfaces only, or include loopback |
| `r` | reset every adjustment |
| `q` | quit — uncaps, unblocks, restores pf |

### How the cap works

`nettop` supplies the rates and `netstat -anv` the sockets, both once a second.
The cap itself is dummynet, macOS's own traffic shaper, driven through a private
pf anchor: two pipes configured to the chosen rate, and rules that send the
target's traffic through them in each direction. `x` swaps those for `block drop`.

pf cannot match on a pid — nothing on macOS can — so the target is identified by
the local ports its sockets currently hold, and the rules are rebuilt from a fresh
`netstat` every second. A brand new connection is therefore unshaped for at most
one second. An app holding more than 200 sockets has only its 200 newest shaped,
and the status line says so rather than quietly under-delivering.

### What it does to your firewall, and what it puts back

Nothing is written to `/etc`. Enabling a cap inserts two anchor references into the
*running* main ruleset by loading a generated copy of `/etc/pf.conf`, then takes a
reference on pf with `pfctl -E`. Quitting empties the anchor, deletes the pipes,
and releases that reference with `pfctl -X` — deliberately *without* a second
reload, since each reload is the disruptive part. What survives is two empty
anchor names that match nothing and are gone at the next boot.

The disruptive part is that first reload. As `/etc/pf.conf` itself warns, some
system services insert anchors into the main ruleset while they run, and reloading
it drops them. `sudo ./netmon.py --check` lists what is currently loaded before you
commit to anything, then exercises the whole path once and tears it down, so you
can see it work without a dashboard in the way.

### The macOS caveat

Monitoring works as your own user. Shaping does not: `pfctl` will not open
`/dev/pf` for anyone but root, so the cap and the cut-off need `sudo ./netmon.py`.
Pressing them without it leaves a note on the status line rather than pretending
the knob moved.

