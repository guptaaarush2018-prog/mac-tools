# Gauge

A menu bar app that shows CPU and memory use, and what's using them.

The menu bar shows `CPU 17%  MEM 13.1G`. CPU turns orange at 60% and red at 85%; memory turns orange or red when macOS reports memory pressure as warning or critical.

Click it to see:

- CPU: total, user and system, core count
- Memory: used of total, pressure, compressed, wired, swap
- **Top CPU** and **Top Memory**: the 8 biggest processes, with CPU (100% = one core) and memory side by side
- Each row's submenu: **Quit**, **Force Quit**, **Show in Finder**

**Group Helpers by App** (⌘G, on by default) adds helper processes into their app, so all of Chrome's renderers show up as one `Google Chrome (24)` row. Quitting a grouped row quits all of its processes.

**Show in Menu Bar** switches between CPU and memory, CPU only, memory only, or just an icon.

Memory for your own processes is the same footprint figure Activity Monitor shows. For system processes, which a normal user can't inspect, Gauge falls back to `ps` (RSS and ps's averaged CPU).

## Build and run

```bash
./build.sh --run            # build into ~/Applications and launch
./build.sh --login --run    # also start it at login
```

Or open `~/Applications/Gauge.app` (Spotlight: "Gauge").

## Launch at login

Turn it on or off with **Launch at Login** in the menu, or from the terminal:

```bash
~/Applications/Gauge.app/Contents/MacOS/Gauge --enable-login
~/Applications/Gauge.app/Contents/MacOS/Gauge --disable-login
```

This creates or removes `~/Library/LaunchAgents/com.aarushgupta.gauge.plist`.

## Can't see it?

On a MacBook with a notch, items that don't fit in the menu bar are hidden behind the notch. Make the item narrower, or ⌘-drag it further right:

```bash
defaults write com.aarushgupta.gauge mode "Icon only"   # or "CPU only" / "Memory only"
pkill -x Gauge; open ~/Applications/Gauge.app
```
