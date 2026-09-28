#!/usr/bin/env python3
"""
resmon - watch and adjust what an app costs you.

A single-file, stdlib-only terminal dashboard for macOS. Pick an application,
watch its live CPU / memory / process-tree footprint, and turn the knobs macOS
actually gives you: scheduling priority, background QoS, a hard CPU cap, and
suspend/resume. Every change is reversible and everything is restored on exit.

Usage:
    ./resmon.py                # pick from the top resource users
    ./resmon.py Chrome         # attach by (partial) name
    ./resmon.py 4213           # attach by pid
    ./resmon.py --list         # plain listing, no TUI
"""

from __future__ import annotations

import argparse
import atexit
import curses
import os
import signal
import subprocess
import sys
import threading
import time
from dataclasses import dataclass, field

SAMPLE_INTERVAL = 1.0       # seconds between ps samples
HISTORY = 120               # samples kept for the sparklines
DUTY_PERIOD = 0.20          # throttle duty-cycle window, seconds
SPARKS = " ▁▂▃▄▅▆▇█"
NICE_STEPS = [-20, -10, -5, 0, 5, 10, 19]

# ---------------------------------------------------------------- ps sampling


@dataclass
class Proc:
    pid: int
    ppid: int
    rss: int            # KiB
    nice: int
    state: str
    cputime: float      # cumulative seconds
    comm: str


def _parse_cputime(raw: str) -> float:
    """ps TIME comes as [[DD-]HH:]MM:SS[.ss]."""
    days = 0.0
    if "-" in raw:
        d, raw = raw.split("-", 1)
        days = float(d)
    parts = raw.split(":")
    secs = 0.0
    for part in parts:
        secs = secs * 60 + float(part)
    return days * 86400 + secs


def snapshot() -> dict[int, Proc]:
    out = subprocess.run(
        ["ps", "-Ao", "pid=,ppid=,rss=,nice=,state=,time=,comm="],
        capture_output=True, text=True,
    ).stdout
    procs: dict[int, Proc] = {}
    for line in out.splitlines():
        fields = line.split(None, 6)
        if len(fields) < 7:
            continue
        pid, ppid, rss, nice, state, cputime, comm = fields
        try:
            procs[int(pid)] = Proc(
                pid=int(pid), ppid=int(ppid), rss=int(rss), nice=int(nice),
                state=state, cputime=_parse_cputime(cputime), comm=comm.strip(),
            )
        except ValueError:
            continue
    return procs


def family(procs: dict[int, Proc], root: int) -> list[int]:
    """The root pid plus every descendant, so helper processes are counted."""
    kids: dict[int, list[int]] = {}
    for p in procs.values():
        kids.setdefault(p.ppid, []).append(p.pid)
    seen, stack = [], [root]
    while stack:
        pid = stack.pop()
        if pid in seen or pid not in procs:
            continue
        seen.append(pid)
        stack.extend(kids.get(pid, ()))
    return seen


def short_name(comm: str) -> str:
    base = os.path.basename(comm)
    return base[:34]


# ------------------------------------------------------------------ throttling


class Throttle:
    """Cap CPU by duty-cycling SIGSTOP/SIGCONT over the process tree.

    The cap is expressed in the same units the dashboard displays (and that
    Activity Monitor uses): percent of a single core, so 200% is two cores
    fully busy. Signal delivery and scheduling make an open-loop duty cycle
    badly inaccurate, so each cycle measures the CPU time the tree actually
    consumed and corrects the next slice toward the target.
    """

    def __init__(self) -> None:
        self.cap: int | None = None      # None = uncapped
        self.pids: list[int] = []
        self.paused = False
        self._on = DUTY_PERIOD / 2
        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None

    # -- helpers ---------------------------------------------------------
    def _signal(self, sig: int) -> None:
        for pid in list(self.pids):
            if pid in (0, 1, os.getpid()):
                continue
            try:
                os.kill(pid, sig)
            except (ProcessLookupError, PermissionError):
                pass

    def _cputime(self) -> float:
        pids = [str(p) for p in self.pids]
        if not pids:
            return 0.0
        out = subprocess.run(["ps", "-o", "time=", "-p", ",".join(pids)],
                             capture_output=True, text=True).stdout
        total = 0.0
        for line in out.split():
            try:
                total += _parse_cputime(line)
            except ValueError:
                pass
        return total

    # -- duty cycle ------------------------------------------------------
    def _run(self) -> None:
        while not self._stop.is_set():
            with self._lock:
                cap, paused, on = self.cap, self.paused, self._on
            if paused or cap is None:
                time.sleep(DUTY_PERIOD)
                continue

            target = DUTY_PERIOD * cap / 100.0     # cpu-seconds per cycle
            before = self._cputime()
            cycle_start = time.monotonic()
            self._signal(signal.SIGCONT)
            slack = on - (time.monotonic() - cycle_start)
            if slack > 0:
                time.sleep(slack)
            if self._stop.is_set():
                break
            self._signal(signal.SIGSTOP)
            slack = DUTY_PERIOD - (time.monotonic() - cycle_start)
            if slack > 0:
                time.sleep(slack)
            used = max(0.0, self._cputime() - before)

            # Damped multiplicative correction; an idle app simply drifts the
            # slice open again, since there is nothing to hold back.
            if used <= 1e-4:
                on = min(DUTY_PERIOD, on * 1.5)
            else:
                on = on * (0.5 + 0.5 * target / used)
            with self._lock:
                self._on = max(0.005, min(DUTY_PERIOD, on))

    def start(self) -> None:
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    # -- controls --------------------------------------------------------
    def set_pids(self, pids: list[int]) -> None:
        with self._lock:
            self.pids = pids

    def max_cap(self) -> int:
        return (os.cpu_count() or 1) * 100

    def set_cap(self, cap: int | None) -> None:
        with self._lock:
            if cap is None or cap >= self.max_cap():
                self.cap = None
            else:
                self.cap = max(5, cap)
            self._on = DUTY_PERIOD / 2
            uncapped = self.cap is None and not self.paused
        if uncapped:
            self._signal(signal.SIGCONT)

    def bump_cap(self, delta: int) -> None:
        current = self.cap if self.cap is not None else self.max_cap()
        self.set_cap(current + delta)

    def toggle_pause(self) -> bool:
        with self._lock:
            self.paused = not self.paused
            paused = self.paused
        self._signal(signal.SIGSTOP if paused else signal.SIGCONT)
        return paused

    def release(self) -> None:
        """Always leave the app running, whatever we did to it."""
        self._stop.set()
        thread, self._thread = self._thread, None
        if thread and thread.is_alive():
            # Join first: a SIGCONT sent while the duty thread is still mid
            # cycle can be followed by its SIGSTOP, freezing the app for good.
            thread.join(timeout=DUTY_PERIOD * 5)
        with self._lock:
            self.cap, self.paused = None, False
        self._signal(signal.SIGCONT)


# --------------------------------------------------------------- adjustments


def renice(pids: list[int], value: int) -> str:
    """Set scheduling niceness, and check that it actually took.

    macOS renice exits 0 even when it silently refuses to lower a value, so
    trust the process table rather than the exit code.
    """
    # macOS renice takes -n as a *relative* increment; the bare priority form
    # is the absolute one.
    res = subprocess.run(["renice", str(value), "-p"] + [str(p) for p in pids],
                         capture_output=True, text=True)
    actual = subprocess.run(["ps", "-o", "nice=", "-p", str(pids[0])],
                            capture_output=True, text=True).stdout.strip()
    try:
        landed = int(actual) == value
    except ValueError:
        landed = res.returncode == 0
    if landed:
        return f"nice = {value}"
    if value < 0 or (actual.lstrip("-").isdigit() and int(actual) > value):
        return f"nice stayed at {actual} — lowering it needs sudo"
    err = (res.stderr or "renice failed").strip().splitlines()
    return err[0][:60] if err else "renice failed"


def taskpolicy(pids: list[int], background: bool) -> str:
    flag = "-b" if background else "-B"
    failed = 0
    for pid in pids:
        res = subprocess.run(["taskpolicy", flag, "-p", str(pid)],
                             capture_output=True, text=True)
        failed += res.returncode != 0
    if failed == len(pids):
        return "taskpolicy refused (try sudo)"
    state = "background QoS on" if background else "background QoS off"
    return f"{state} ({len(pids) - failed}/{len(pids)} procs)"


# ------------------------------------------------------------------- rendering


def put(win, y: int, x: int, text: str, width: int | None = None,
        attr: int = curses.A_NORMAL) -> None:
    """Write clamped to the window: the bottom-right cell always errors."""
    h, w = win.getmaxyx()
    if y < 0 or y >= h or x >= w:
        return
    limit = w - x - (1 if y == h - 1 else 0)
    if width is not None:
        limit = min(limit, width)
    if limit <= 0:
        return
    try:
        win.addnstr(y, x, text, limit, attr)
    except curses.error:
        pass


def spark(series: list[float], width: int, ceiling: float) -> str:
    if width <= 0:
        return ""
    data = series[-width:]
    ceiling = max(ceiling, 1e-6)
    cells = []
    for value in data:
        idx = int(round(min(value / ceiling, 1.0) * (len(SPARKS) - 1)))
        cells.append(SPARKS[idx])
    return "".join(cells).rjust(width)


def human_mb(kib: float) -> str:
    mb = kib / 1024
    return f"{mb/1024:.2f} GB" if mb >= 1024 else f"{mb:.0f} MB"


def bar(fraction: float, width: int) -> str:
    fraction = max(0.0, min(1.0, fraction))
    filled = int(round(fraction * width))
    return "█" * filled + "·" * (width - filled)


@dataclass
class Session:
    pid: int
    name: str
    cpu_hist: list[float] = field(default_factory=list)
    mem_hist: list[float] = field(default_factory=list)
    members: list[Proc] = field(default_factory=list)
    cpu: float = 0.0
    rss: int = 0
    nice: int = 0
    background: bool = False
    message: str = ""


ARROWS = {ord("A"): curses.KEY_UP, ord("B"): curses.KEY_DOWN,
          ord("C"): curses.KEY_RIGHT, ord("D"): curses.KEY_LEFT}


def read_key(stdscr) -> int:
    """getch, with arrow keys decoded by hand.

    In non-blocking mode ncurses often hands back the bare ESC of an arrow
    sequence instead of translating it, so finish the job ourselves.
    """
    key = stdscr.getch()
    if key != 27:
        return key
    stdscr.nodelay(True)
    try:
        nxt = stdscr.getch()
        if nxt in (ord("["), ord("O")):
            return ARROWS.get(stdscr.getch(), -1)
        return -1 if nxt != -1 else 27
    finally:
        stdscr.timeout(200)


# ----------------------------------------------------------------- the picker


def top_processes(limit: int = 25) -> list[tuple[Proc, float]]:
    first = snapshot()
    time.sleep(0.4)
    second = snapshot()
    rows = []
    for pid, proc in second.items():
        prev = first.get(pid)
        if not prev or proc.ppid == 0:
            continue
        cpu = max(0.0, (proc.cputime - prev.cputime) / 0.4 * 100)
        rows.append((proc, cpu))
    rows.sort(key=lambda r: (-r[1], -r[0].rss))
    return rows[:limit]


def pick(stdscr) -> int | None:
    rows = top_processes()
    curses.curs_set(0)
    stdscr.timeout(200)
    cursor, filter_text = 0, ""
    while True:
        view = [r for r in rows
                if filter_text.lower() in short_name(r[0].comm).lower()]
        cursor = max(0, min(cursor, len(view) - 1))
        stdscr.erase()
        h, w = stdscr.getmaxyx()
        put(stdscr, 0, 0, " resmon — pick an application ".ljust(w),
                       w, curses.A_REVERSE)
        put(stdscr, 1, 0, f" filter: {filter_text}_", w, curses.A_DIM)
        for i, (proc, cpu) in enumerate(view[: h - 4]):
            line = (f"  {proc.pid:>7}  {cpu:>6.1f}%  {human_mb(proc.rss):>9}  "
                    f"{short_name(proc.comm)}")
            attr = curses.A_REVERSE if i == cursor else curses.A_NORMAL
            put(stdscr, 3 + i, 0, line.ljust(w), w, attr)
        put(stdscr, h - 1, 0,
                       " ↑/↓ move · enter attach · type to filter · q quit"
                       .ljust(w), w, curses.A_DIM)
        stdscr.refresh()

        key = read_key(stdscr)
        if key == -1:
            continue
        if key in (curses.KEY_UP, ord("k")) and filter_text == "":
            cursor -= 1
        elif key in (curses.KEY_DOWN, ord("j")) and filter_text == "":
            cursor += 1
        elif key == curses.KEY_UP:
            cursor -= 1
        elif key == curses.KEY_DOWN:
            cursor += 1
        elif key in (10, 13):
            return view[cursor][0].pid if view else None
        elif key in (curses.KEY_BACKSPACE, 127, 8):
            filter_text = filter_text[:-1]
        elif key == ord("q") and filter_text == "":
            return None
        elif 32 <= key < 127:
            filter_text += chr(key)


# ---------------------------------------------------------------- the monitor


HELP = [
    ("↑ / ↓", "CPU cap  ±10%  (100% = one full core)"),
    ("0", "remove cap"),
    ("[ / ]", "nice  lower / higher (nicer = less CPU)"),
    ("b", "toggle background QoS (taskpolicy)"),
    ("space", "suspend / resume"),
    ("r", "reset every adjustment"),
    ("q", "quit — uncaps, resumes, restores QoS & nice"),
]


def monitor(stdscr, pid: int, throttle: Throttle) -> str | None:
    curses.curs_set(0)
    stdscr.nodelay(True)
    stdscr.timeout(200)

    procs = snapshot()
    if pid in (0, 1, os.getpid()):
        raise SystemExit("refusing to attach to pid %d" % pid)
    if pid not in procs:
        raise SystemExit(f"pid {pid} is gone")
    sess = Session(pid=pid, name=short_name(procs[pid].comm))
    sess.nice = original_nice = procs[pid].nice
    prev, prev_t = procs, time.monotonic()
    last_sample = prev_t   # wait a full interval before the first CPU figure

    while True:
        now = time.monotonic()
        if now - last_sample >= SAMPLE_INTERVAL:
            last_sample = now
            procs = snapshot()
            if pid not in procs:
                sess.message = "process exited"
                sess.cpu, sess.rss = 0.0, 0
                sess.members = []
                throttle.set_pids([])
            else:
                pids = family(procs, pid)
                throttle.set_pids(pids)
                dt = max(now - prev_t, SAMPLE_INTERVAL / 2)
                cpu = 0.0
                for p in pids:
                    old = prev.get(p)
                    if old:
                        cpu += max(0.0, procs[p].cputime - old.cputime) / dt * 100
                sess.cpu = cpu
                sess.members = sorted((procs[p] for p in pids),
                                      key=lambda p: -p.rss)
                sess.rss = sum(p.rss for p in sess.members)
                sess.nice = procs[pid].nice
                prev, prev_t = procs, now
            sess.cpu_hist = (sess.cpu_hist + [sess.cpu])[-HISTORY:]
            sess.mem_hist = (sess.mem_hist + [sess.rss])[-HISTORY:]

        draw(stdscr, sess, throttle)

        key = read_key(stdscr)
        if key == -1:
            continue
        pids = [p.pid for p in sess.members] or [pid]
        if key == ord("q"):
            return restore(pids, sess, throttle, original_nice)
        elif key in (curses.KEY_UP, curses.KEY_RIGHT, ord("k"), ord("+"), ord("=")):
            throttle.bump_cap(+10)
            sess.message = cap_label(throttle)
        elif key in (curses.KEY_DOWN, curses.KEY_LEFT, ord("j"), ord("-")):
            if throttle.cap is None:
                # First press starts from what the app is using right now,
                # so one keystroke already bites instead of stepping down
                # from the machine's theoretical maximum.
                throttle.set_cap(max(10, int(sess.cpu // 10) * 10))
            else:
                throttle.bump_cap(-10)
            sess.message = cap_label(throttle)
        elif key == ord("0"):
            throttle.set_cap(None)
            sess.message = "CPU cap removed"
        elif key == ord("]"):
            nxt = next((n for n in NICE_STEPS if n > sess.nice), NICE_STEPS[-1])
            note = renice(pids, nxt)
            if note.startswith("nice =") and os.geteuid() != 0:
                note += "  (sudo needed to lower it again)"
            sess.message = note
        elif key == ord("["):
            nxt = next((n for n in reversed(NICE_STEPS) if n < sess.nice),
                       NICE_STEPS[0])
            sess.message = renice(pids, nxt)
        elif key == ord("b"):
            sess.background = not sess.background
            sess.message = taskpolicy(pids, sess.background)
        elif key == ord(" "):
            sess.message = "suspended" if throttle.toggle_pause() else "resumed"
        elif key == ord("r"):
            throttle.set_cap(None)
            if throttle.paused:
                throttle.toggle_pause()
            if sess.background:
                taskpolicy(pids, False)
                sess.background = False
            note = renice(pids, original_nice)
            sess.message = ("reset to defaults" if note.startswith("nice =")
                            else f"reset, except nice: {note}")


def restore(pids: list[int], sess: Session, throttle: Throttle,
            original_nice: int) -> str | None:
    """Undo everything on the way out, and say so if macOS won't let us."""
    throttle.set_cap(None)
    if throttle.paused:
        throttle.toggle_pause()
    if sess.background:
        taskpolicy(pids, False)
    if sess.nice != original_nice:
        note = renice(pids, original_nice)
        if not note.startswith("nice ="):
            return (f"heads up: nice is still {sess.nice} (was {original_nice}). "
                    f"macOS only lets root lower it — "
                    f"run: sudo renice {original_nice} -p "
                    + " ".join(str(p) for p in pids))
    return None


def cap_label(throttle: Throttle) -> str:
    return "off" if throttle.cap is None else f"{throttle.cap}% CPU"


def draw(stdscr, sess: Session, throttle: Throttle) -> None:
    stdscr.erase()
    h, w = stdscr.getmaxyx()
    cores = os.cpu_count() or 1

    count = len(sess.members)
    header = (f" {sess.name}  ·  pid {sess.pid}  ·  "
              f"{count} process{'' if count == 1 else 'es'} ")
    put(stdscr, 0, 0, header.ljust(w), w, curses.A_REVERSE | curses.A_BOLD)

    graph_w = max(10, w - 26)
    ceiling = max(100.0, max(sess.cpu_hist or [0]) )
    put(stdscr, 2, 2, f"CPU {sess.cpu:7.1f}%", 20, curses.A_BOLD)
    put(stdscr, 2, 22, spark(sess.cpu_hist, graph_w, ceiling), graph_w)
    put(stdscr, 3, 2, f"of {cores * 100}% total", 20, curses.A_DIM)
    stdscr.addnstr(3, 22, bar(sess.cpu / (cores * 100), graph_w), graph_w)

    mem_ceiling = max(sess.mem_hist or [1])
    put(stdscr, 5, 2, f"MEM {human_mb(sess.rss):>9}", 20, curses.A_BOLD)
    put(stdscr, 5, 22, spark(sess.mem_hist, graph_w, mem_ceiling), graph_w)
    put(stdscr, 6, 2, "peak in window", 20, curses.A_DIM)
    put(stdscr, 6, 22, human_mb(mem_ceiling), graph_w, curses.A_DIM)

    cap = cap_label(throttle)
    state = "SUSPENDED" if throttle.paused else "running"
    qos = "background" if sess.background else "normal"
    knobs = (f"  cap {cap:<12}   nice {sess.nice:<4}   qos {qos:<11}"
             f"   {state}")
    put(stdscr, 8, 0, knobs.ljust(w), w, curses.A_REVERSE)

    row = 10
    put(stdscr, row, 2, "PROCESS TREE", w - 4, curses.A_DIM)
    row += 1
    for proc in sess.members[: max(0, h - row - len(HELP) - 4)]:
        line = (f"  {proc.pid:>7}  {human_mb(proc.rss):>9}  n{proc.nice:<3} "
                f" {proc.state:<4} {short_name(proc.comm)}")
        put(stdscr, row, 0, line, w)
        row += 1

    row = h - len(HELP) - 2
    for key, label in HELP:
        if row >= h - 1:
            break
        put(stdscr, row, 2, f"{key:>7}  ", 12, curses.A_BOLD)
        put(stdscr, row, 16, label, w - 17, curses.A_DIM)
        row += 1

    if sess.message:
        put(stdscr, h - 1, 0, f" {sess.message} ".ljust(w), w,
                       curses.A_REVERSE)
    stdscr.refresh()


# ------------------------------------------------------------------ entrypoint


def resolve(target: str) -> int | None:
    if target.isdigit():
        return int(target)
    procs = snapshot()
    matches = [p for p in procs.values()
               if target.lower() in short_name(p.comm).lower()]
    if not matches:
        # comm is only the executable name; fall back to the full command line.
        found = subprocess.run(["pgrep", "-i", "-f", target],
                               capture_output=True, text=True).stdout.split()
        matches = [procs[int(pid)] for pid in found if int(pid) in procs]
    if not matches:
        return None
    # Prefer the shallowest match: the app itself, not one of its helpers.
    by_pid = {p.pid for p in matches}
    roots = [p for p in matches if p.ppid not in by_pid]
    return max(roots or matches, key=lambda p: p.rss).pid


def main() -> int:
    ap = argparse.ArgumentParser(description="Watch and adjust an app's resource use.")
    ap.add_argument("target", nargs="?", help="pid or partial process name")
    ap.add_argument("--list", action="store_true", help="list top processes and exit")
    args = ap.parse_args()

    if args.list:
        print(f"{'PID':>8} {'CPU%':>7} {'MEM':>10}  NAME")
        for proc, cpu in top_processes(40):
            print(f"{proc.pid:>8} {cpu:>7.1f} {human_mb(proc.rss):>10}  "
                  f"{short_name(proc.comm)}")
        return 0

    pid = None
    if args.target:
        pid = resolve(args.target)
        if pid is None:
            print(f"no process matches {args.target!r} "
                  f"(try: {sys.argv[0]} --list)", file=sys.stderr)
            return 1

    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        print("the dashboard needs a terminal; use --list here", file=sys.stderr)
        return 1

    throttle = Throttle()
    atexit.register(throttle.release)
    throttle.start()

    try:
        def run(stdscr):
            target = pid if pid is not None else pick(stdscr)
            if target is None:
                return None
            return monitor(stdscr, target, throttle)
        note = curses.wrapper(run)
    finally:
        throttle.release()

    if note:                       # informational, not a failure
        print(note, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
