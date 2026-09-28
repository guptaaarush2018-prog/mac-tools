#!/usr/bin/env python3
"""
netmon - watch and shape what an app costs your network.

The sibling of resmon. Pick an application, watch what its whole process tree
is actually pulling down and pushing up, see every socket it holds open, and
turn the one knob macOS really gives you: a bandwidth cap, applied through
dummynet and pf. Every change is reversible and everything is restored on exit.

Usage:
    ./netmon.py                # pick from the top network users
    ./netmon.py Chrome         # attach by (partial) name
    ./netmon.py 4213           # attach by pid
    ./netmon.py --list         # plain listing, no TUI
    sudo ./netmon.py --check   # verify the pf/dummynet plumbing, then exit

Monitoring works as your own user. Shaping needs sudo, because pf does.
"""

from __future__ import annotations

import argparse
import atexit
import curses
import os
import pty
import re
import shlex
import signal
import subprocess
import sys
import tempfile
import threading
import time
from dataclasses import dataclass, field

SAMPLE_INTERVAL = 1.0       # seconds between nettop samples
WATCHDOG_MARK = "netmon-nettop-watchdog"   # argv marker, so orphans are findable
HISTORY = 120               # samples kept for the sparklines
SPARKS = " ▁▂▃▄▅▆▇█"

# Bandwidth cap steps, Kbit/s. Coarse at the top, fine at the bottom, because
# the interesting question is usually "can it live on very little" rather than
# "is 60 or 70 Mbit better".
RATE_STEPS = [32, 64, 128, 256, 512, 1024, 2048, 5120,
              10240, 25600, 51200, 102400]

PIPE_IN, PIPE_OUT = 27101, 27102    # dummynet pipe numbers, ours alone
ANCHOR = "netmon"
PF_CONF = "/etc/pf.conf"
MAX_PORTS = 200             # pf rules stay sane; see sync() for what happens

# ------------------------------------------------------------- ps: the tree


@dataclass
class Proc:
    pid: int
    ppid: int
    comm: str


def snapshot() -> dict[int, Proc]:
    out = subprocess.run(["ps", "-Ao", "pid=,ppid=,comm="],
                         capture_output=True, text=True).stdout
    procs: dict[int, Proc] = {}
    for line in out.splitlines():
        fields = line.split(None, 2)
        if len(fields) < 3:
            continue
        try:
            procs[int(fields[0])] = Proc(int(fields[0]), int(fields[1]),
                                         fields[2].strip())
        except ValueError:
            continue
    return procs


def family(procs: dict[int, Proc], root: int) -> list[int]:
    """The root pid plus every descendant — browsers hide their traffic in
    helper processes, so the tree is the only honest unit."""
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
    return os.path.basename(comm)[:34]


# ------------------------------------------------------- nettop: the rates


def _kill_group(pid: int, sig: int) -> None:
    """Signal a child's whole process group, falling back to the child."""
    try:
        os.killpg(os.getpgid(pid), sig)
    except (ProcessLookupError, PermissionError):
        pass
    except OSError:
        try:
            os.kill(pid, sig)
        except OSError:
            pass


def sweep_orphans() -> int:
    """Kill nettop samplers left behind by an earlier netmon that died hard.

    Older builds spawned nettop with no watchdog, so a SIGKILL or a closed
    terminal stranded it at launchd burning a core apiece. Match only our own
    argv signature -- the watchdog marker, or the exact nettop flag set -- and
    only processes already reparented to pid 1, so a nettop the user is
    running themselves is never touched.
    """
    out = subprocess.run(["ps", "-Ao", "pid=,ppid=,args="],
                         capture_output=True, text=True).stdout
    killed = 0
    for line in out.splitlines():
        parts = line.split(None, 2)
        if len(parts) < 3:
            continue
        pid, ppid, argv = parts
        if ppid != "1" or pid == str(os.getpid()):
            continue
        # nettop rewrites its own argv, so the comma in "-J bytes_in,bytes_out"
        # comes back out of ps as a space. Match the pieces, not the literal.
        ours = WATCHDOG_MARK in argv or (
            argv.startswith("nettop ")
            and "bytes_in" in argv and "bytes_out" in argv)
        if not ours:
            continue
        try:
            _kill_group(int(pid), signal.SIGTERM)
            killed += 1
        except (ValueError, OSError):
            pass
    return killed


class Sampler:
    """Streams `nettop` in delta mode and publishes per-pid byte deltas.

    nettop's first sample is cumulative-since-boot and the rest are deltas, so
    the first one is thrown away — otherwise every app appears to transfer its
    entire lifetime's traffic in the first second.

    It runs on a pty rather than a pipe. Into a pipe nettop block-buffers, and
    the first sample does not appear until 4KB of CSV has piled up — half a
    minute of staring at an empty dashboard.
    """

    def __init__(self, external_only: bool = True) -> None:
        self.external_only = external_only
        self._lock = threading.Lock()
        self._latest: dict[int, tuple[int, int]] = {}
        self._stamp = 0.0
        self._seq = 0
        self._proc: subprocess.Popen | None = None
        self._tty = None
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None

    def start(self) -> None:
        self._stop.clear()
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    @staticmethod
    def _watchdog_argv(cmd: list[str]) -> list[str]:
        """Wrap nettop in a shell that outlives it only as long as we live.

        atexit and signal handlers cover a clean exit, an uncaught exception
        and a SIGTERM, but nothing in this process runs after SIGKILL or a
        hard crash. nettop would then survive, reparented to launchd, writing
        into a pty whose read end is gone -- which is not a quiet leak: it
        spins on EIO at over 100% CPU, forever. So the guarantee has to live
        in the child. The shell polls our pid and takes nettop down with it.
        """
        inner = " ".join(shlex.quote(c) for c in cmd)
        return ["sh", "-c",
                f'{inner} & child=$!; '
                f'while kill -0 {os.getpid()} 2>/dev/null; do sleep 1; done; '
                f'kill -TERM $child 2>/dev/null',
                WATCHDOG_MARK]

    def _run(self) -> None:
        cmd = ["nettop", "-P", "-x", "-d", "-n", "-s", "1", "-L", "0",
               "-J", "bytes_in,bytes_out"]
        if self.external_only:
            # Drop loopback: mDNSResponder and friends move hundreds of
            # megabytes that never touch the network you are paying for.
            cmd += ["-t", "external"]
        master, slave = pty.openpty()
        try:
            self._proc = subprocess.Popen(
                self._watchdog_argv(cmd), stdin=slave, stdout=slave,
                stderr=subprocess.DEVNULL, close_fds=True,
                # Its own process group, so stop() can take down the whole
                # thing: killing the shell alone would orphan nettop again.
                start_new_session=True)
        except FileNotFoundError:
            os.close(master)
            os.close(slave)
            return
        finally:
            os.close(slave)
        self._tty = os.fdopen(master, "r", errors="replace")
        current: dict[int, tuple[int, int]] = {}
        first = True
        for line in self._tty:
            if self._stop.is_set():
                break
            line = line.strip()
            if not line:
                continue
            if line.startswith(","):        # header row = sample boundary
                if current:                 # a sample just finished
                    if first:
                        first = False       # that one was cumulative: drop it
                    else:
                        with self._lock:
                            self._latest = current
                            self._stamp = time.monotonic()
                            self._seq += 1
                    current = {}
                continue
            parts = line.split(",")
            if len(parts) < 3:
                continue
            name_pid, raw_in, raw_out = parts[0], parts[1], parts[2]
            if "." not in name_pid:
                continue
            try:
                pid = int(name_pid.rsplit(".", 1)[1])
                current[pid] = (int(raw_in), int(raw_out))
            except ValueError:
                continue

    def rates(self, pids: list[int]) -> tuple[float, float]:
        """Bytes/sec in and out for a set of pids, from the last sample."""
        with self._lock:
            latest, stamp = self._latest, self._stamp
        if not latest or stamp == 0.0:
            return 0.0, 0.0
        got_in = sum(latest.get(p, (0, 0))[0] for p in pids)
        got_out = sum(latest.get(p, (0, 0))[1] for p in pids)
        return got_in / SAMPLE_INTERVAL, got_out / SAMPLE_INTERVAL

    def all_rates(self) -> dict[int, tuple[float, float]]:
        with self._lock:
            latest = dict(self._latest)
        return {p: (i / SAMPLE_INTERVAL, o / SAMPLE_INTERVAL)
                for p, (i, o) in latest.items()}

    def seq(self) -> int:
        with self._lock:
            return self._seq

    def restart(self, external_only: bool) -> None:
        self.stop()
        self.external_only = external_only
        with self._lock:
            self._latest, self._stamp = {}, 0.0
        self.start()

    def stop(self) -> None:
        self._stop.set()
        proc, self._proc = self._proc, None
        if proc and proc.poll() is None:
            # The whole group: the wrapper shell and the nettop under it.
            _kill_group(proc.pid, signal.SIGTERM)
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                _kill_group(proc.pid, signal.SIGKILL)
                try:
                    proc.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    pass
        # Closing the pty is what unblocks the reader thread; terminating
        # nettop alone leaves it parked in read().
        tty, self._tty = self._tty, None
        if tty:
            try:
                tty.close()
            except OSError:
                pass
        thread, self._thread = self._thread, None
        if thread and thread.is_alive():
            thread.join(timeout=2)


# -------------------------------------------------- netstat: the connections


@dataclass
class Conn:
    pid: int
    proto: str
    local_port: int
    remote: str
    state: str
    rx: int
    tx: int


_PID_TOKEN = re.compile(r":(\d+)$")


def _split_addr(addr: str) -> tuple[str, int]:
    """macOS writes v4 as 1.2.3.4.443 and v6 as [fe80::1]:443."""
    if addr.startswith("["):
        host, _, port = addr.rpartition("]:")
        return host.lstrip("["), int(port) if port.isdigit() else 0
    host, _, port = addr.rpartition(".")
    return host, int(port) if port.isdigit() else 0


def connections() -> list[Conn]:
    """Every TCP/UDP socket with its owning pid and per-socket byte counters.

    netstat -anv carries pid, rxbytes and txbytes in one pass, which beats
    forking lsof per process and gives the local ports the shaper needs.
    """
    conns: list[Conn] = []
    for proto_flag in ("tcp", "udp"):
        out = subprocess.run(["netstat", "-anv", "-p", proto_flag],
                             capture_output=True, text=True).stdout
        for line in out.splitlines():
            fields = line.split()
            if len(fields) < 9 or not fields[0].startswith(proto_flag):
                continue
            is_tcp = proto_flag == "tcp"
            state = fields[5] if is_tcp else ""
            rx_idx = 6 if is_tcp else 5
            try:
                rx, tx = int(fields[rx_idx]), int(fields[rx_idx + 1])
            except (ValueError, IndexError):
                continue
            pid = 0
            for token in fields[rx_idx + 2:]:
                match = _PID_TOKEN.search(token)
                if match:
                    pid = int(match.group(1))
                    break
            if not pid:
                continue
            _, lport = _split_addr(fields[3])
            if not lport:
                # An unbound socket (*.*): no port to show and none to shape.
                continue
            rhost, rport = _split_addr(fields[4])
            remote = "—" if rhost in ("*", "") else f"{rhost}:{rport}"
            conns.append(Conn(pid, fields[0], lport, remote, state, rx, tx))
    return conns


# ------------------------------------------------------------- pf: the knob


class ShaperError(RuntimeError):
    pass


class Shaper:
    """Bandwidth cap and cut-off, via dummynet pipes and a private pf anchor.

    pf cannot match on a pid, so the target is identified by the local ports
    its sockets currently hold. Those change as connections come and go, so
    the rule set is rebuilt from a fresh netstat on every sample — a brand new
    connection is unshaped for at most one second.

    Nothing is written to /etc. Enabling inserts two anchor references into
    the running main ruleset by reloading a generated copy of /etc/pf.conf;
    teardown empties the anchor rather than reloading again, so the leftovers
    are two inert anchor names that vanish at the next boot.
    """

    def __init__(self) -> None:
        self.rate: int | None = None        # Kbit/s, None = uncapped
        self.blocked = False
        self.armed = False                  # ruleset loaded, pf enabled by us
        self.ports: set[int] = set()
        self.truncated = 0
        self._token: str | None = None

    # -- shell helpers ---------------------------------------------------
    @staticmethod
    def _run(cmd: list[str], stdin: str | None = None) -> subprocess.CompletedProcess:
        return subprocess.run(cmd, input=stdin, capture_output=True, text=True)

    @staticmethod
    def available() -> bool:
        return os.geteuid() == 0

    # -- setup / teardown ------------------------------------------------
    def _arm(self) -> None:
        if self.armed:
            return
        if not self.available():
            raise ShaperError("shaping needs sudo — pf does not talk to mortals")
        try:
            with open(PF_CONF) as handle:
                base = handle.read().splitlines()
        except OSError as exc:
            raise ShaperError(f"cannot read {PF_CONF}: {exc}") from exc

        # pf demands rules in order: normalization, translation, dummynet,
        # then filtering. Slot ours in beside the com.apple ones rather than
        # appending, which would land the dummynet anchor after a filter rule.
        out: list[str] = []
        placed_dn = placed_filter = False
        for line in base:
            out.append(line)
            stripped = line.strip()
            if stripped.startswith("dummynet-anchor") and not placed_dn:
                out.append(f'dummynet-anchor "{ANCHOR}"')
                placed_dn = True
            elif (stripped.startswith("anchor") and not placed_filter
                    and placed_dn):
                out.append(f'anchor "{ANCHOR}"')
                placed_filter = True
        if not placed_dn:
            out.append(f'dummynet-anchor "{ANCHOR}"')
        if not placed_filter:
            out.append(f'anchor "{ANCHOR}"')

        with tempfile.NamedTemporaryFile("w", suffix=".conf", delete=False) as tmp:
            tmp.write("\n".join(out) + "\n")
            path = tmp.name
        try:
            res = self._run(["pfctl", "-f", path])
            if res.returncode != 0:
                raise ShaperError((res.stderr or "pfctl -f failed").strip()
                                  .splitlines()[0][:70])
            res = self._run(["pfctl", "-E"])
            match = re.search(r"Token\s*:\s*(\d+)", res.stderr + res.stdout)
            self._token = match.group(1) if match else None
        finally:
            os.unlink(path)
        self.armed = True

    def release(self) -> None:
        """Leave the network exactly as we found it, whatever happened."""
        if not self.armed:
            return
        self.armed = False
        self._run(["pfctl", "-a", ANCHOR, "-F", "all"])
        for pipe in (PIPE_IN, PIPE_OUT):
            self._run(["dnctl", "pipe", str(pipe), "delete"])
        if self._token:
            self._run(["pfctl", "-X", self._token])
            self._token = None
        self.rate, self.blocked, self.ports = None, False, set()

    # -- the rules -------------------------------------------------------
    def _ruleset(self) -> str:
        if not self.ports or (self.rate is None and not self.blocked):
            return ""
        ports = " ".join(str(p) for p in sorted(self.ports))
        if self.blocked:
            return (f"block drop in quick proto {{ tcp udp }} "
                    f"from any to any port {{ {ports} }}\n"
                    f"block drop out quick proto {{ tcp udp }} "
                    f"from any port {{ {ports} }} to any\n")
        return (f"dummynet in quick proto {{ tcp udp }} "
                f"from any to any port {{ {ports} }} pipe {PIPE_IN}\n"
                f"dummynet out quick proto {{ tcp udp }} "
                f"from any port {{ {ports} }} to any pipe {PIPE_OUT}\n")

    def sync(self, ports: set[int]) -> None:
        """Re-point the rules at the target's current sockets."""
        if self.rate is None and not self.blocked:
            return
        self.truncated = max(0, len(ports) - MAX_PORTS)
        # Newest sockets first: an app that churns connections is better served
        # by shaping what it just opened than what it opened first.
        self.ports = set(sorted(ports, reverse=True)[:MAX_PORTS])
        self._arm()
        if self.rate is not None:
            for pipe in (PIPE_IN, PIPE_OUT):
                self._run(["dnctl", "pipe", str(pipe), "config",
                           "bw", f"{self.rate}Kbit/s"])
        res = self._run(["pfctl", "-a", ANCHOR, "-f", "-"], stdin=self._ruleset())
        if res.returncode != 0:
            raise ShaperError((res.stderr or "anchor load failed").strip()
                              .splitlines()[0][:70])

    def set_rate(self, rate: int | None, ports: set[int]) -> None:
        self._apply("rate", rate, ports)

    def set_blocked(self, blocked: bool, ports: set[int]) -> None:
        self._apply("blocked", blocked, ports)

    def _apply(self, knob: str, value, ports: set[int]) -> None:
        """Move one knob, and put it back if pf refuses — otherwise the
        display would claim a cap that was never loaded."""
        previous = getattr(self, knob)
        setattr(self, knob, value)
        try:
            if self.rate is None and not self.blocked:
                self._clear()
            else:
                self.sync(ports)
        except ShaperError:
            setattr(self, knob, previous)
            raise

    def _clear(self) -> None:
        if self.armed:
            self._run(["pfctl", "-a", ANCHOR, "-F", "all"])
        self.ports, self.truncated = set(), 0


# ------------------------------------------------------------------ display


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
    ceiling = max(ceiling, 1e-6)
    cells = []
    for value in series[-width:]:
        idx = int(round(min(value / ceiling, 1.0) * (len(SPARKS) - 1)))
        cells.append(SPARKS[idx])
    return "".join(cells).rjust(width)


def bar(fraction: float, width: int) -> str:
    fraction = max(0.0, min(1.0, fraction))
    filled = int(round(fraction * width))
    return "█" * filled + "·" * (width - filled)


def human_rate(bytes_per_sec: float) -> str:
    """Bandwidth is quoted in bits, the way links and ISPs are sold."""
    bits = bytes_per_sec * 8
    for unit, scale in (("Gb", 1e9), ("Mb", 1e6), ("Kb", 1e3)):
        if bits >= scale:
            return f"{bits / scale:.1f} {unit}/s"
    return f"{bits:.0f} b/s"


def human_bytes(count: float) -> str:
    for unit, scale in (("GB", 1 << 30), ("MB", 1 << 20), ("KB", 1 << 10)):
        if count >= scale:
            return f"{count / scale:.1f} {unit}"
    return f"{count:.0f} B"


def rate_label(kbit: int | None) -> str:
    if kbit is None:
        return "off"
    return f"{kbit / 1024:.0f} Mb/s" if kbit >= 1024 else f"{kbit} Kb/s"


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


# ------------------------------------------------------------- the roll-up


def tree_root(procs: dict[int, Proc], pid: int) -> int:
    """Climb to the topmost process below launchd.

    Browsers and Electron apps do all their networking in helper processes, so
    a per-pid listing points at 'Google Chrome H' and never at Chrome. Rolling
    each figure up to its application makes the picker answer the question
    actually being asked.
    """
    seen = set()
    while pid in procs and pid not in seen:
        seen.add(pid)
        parent = procs[pid].ppid
        if parent in (0, 1) or parent not in procs:
            return pid
        pid = parent
    return pid


def top_talkers(sampler: Sampler, limit: int = 25) -> list[tuple[Proc, float, float]]:
    procs = snapshot()
    totals: dict[int, list[float]] = {}
    for pid, (rx, tx) in sampler.all_rates().items():
        if pid not in procs:
            continue
        root = tree_root(procs, pid)
        entry = totals.setdefault(root, [0.0, 0.0])
        entry[0] += rx
        entry[1] += tx
    rows = [(procs[pid], rx, tx) for pid, (rx, tx) in totals.items()
            if pid in procs]
    rows.sort(key=lambda r: -(r[1] + r[2]))
    return rows[:limit]


# ----------------------------------------------------------------- session


@dataclass
class Session:
    pid: int
    name: str
    in_hist: list[float] = field(default_factory=list)
    out_hist: list[float] = field(default_factory=list)
    in_rate: float = 0.0
    out_rate: float = 0.0
    total_in: float = 0.0
    total_out: float = 0.0
    members: list[int] = field(default_factory=list)
    conns: list[Conn] = field(default_factory=list)
    external_only: bool = True
    message: str = ""


# ------------------------------------------------------------- the picker


def pick(stdscr, sampler: Sampler) -> int | None:
    curses.curs_set(0)
    stdscr.timeout(200)
    cursor, filter_text = 0, ""
    rows: list[tuple[Proc, float, float]] = []
    last_seq = -1
    while True:
        if sampler.seq() != last_seq:
            last_seq = sampler.seq()
            rows = top_talkers(sampler)
        view = [r for r in rows
                if filter_text.lower() in short_name(r[0].comm).lower()]
        cursor = max(0, min(cursor, len(view) - 1))
        stdscr.erase()
        h, w = stdscr.getmaxyx()
        put(stdscr, 0, 0, " netmon — pick an application ".ljust(w), w,
            curses.A_REVERSE)
        put(stdscr, 1, 0, f" filter: {filter_text}_", w, curses.A_DIM)
        if not rows:
            put(stdscr, 3, 2, "listening…", w - 4, curses.A_DIM)
        put(stdscr, 2, 0, f"  {'PID':>7}  {'IN':>11}  {'OUT':>11}  NAME", w,
            curses.A_DIM)
        for i, (proc, rx, tx) in enumerate(view[: h - 5]):
            line = (f"  {proc.pid:>7}  {human_rate(rx):>11}  "
                    f"{human_rate(tx):>11}  {short_name(proc.comm)}")
            attr = curses.A_REVERSE if i == cursor else curses.A_NORMAL
            put(stdscr, 3 + i, 0, line.ljust(w), w, attr)
        put(stdscr, h - 1, 0,
            " ↑/↓ move · enter attach · type to filter · q quit".ljust(w), w,
            curses.A_DIM)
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


# ------------------------------------------------------------- the monitor


HELP = [
    ("↑ / ↓", "bandwidth cap  up / down a step"),
    ("0", "remove cap"),
    ("x", "cut the app off the network entirely"),
    ("e", "scope: external interfaces only / include loopback"),
    ("r", "reset every adjustment"),
    ("q", "quit — uncaps, unblocks, restores pf"),
]


def apply_or_report(sess: Session, action) -> bool:
    """Run a shaper change; on refusal leave the reason on the status line."""
    try:
        action()
        return True
    except ShaperError as exc:
        sess.message = str(exc)
        return False


def monitor(stdscr, pid: int, sampler: Sampler, shaper: Shaper) -> None:
    curses.curs_set(0)
    stdscr.nodelay(True)
    stdscr.timeout(200)

    procs = snapshot()
    if pid in (0, 1, os.getpid()):
        raise SystemExit(f"refusing to attach to pid {pid}")
    if pid not in procs:
        raise SystemExit(f"pid {pid} is gone")
    sess = Session(pid=pid, name=short_name(procs[pid].comm))
    last_seq = -1

    while True:
        seq = sampler.seq()
        if seq != last_seq:
            last_seq = seq
            procs = snapshot()
            if pid not in procs:
                sess.message = "process exited"
                sess.in_rate = sess.out_rate = 0.0
                sess.members, sess.conns = [], []
                apply_or_report(sess, lambda: shaper.sync(set()))
            else:
                sess.members = family(procs, pid)
                sess.in_rate, sess.out_rate = sampler.rates(sess.members)
                sess.total_in += sess.in_rate * SAMPLE_INTERVAL
                sess.total_out += sess.out_rate * SAMPLE_INTERVAL
                owned = set(sess.members)
                sess.conns = sorted((c for c in connections() if c.pid in owned),
                                    key=lambda c: -(c.rx + c.tx))
                apply_or_report(
                    sess, lambda: shaper.sync({c.local_port for c in sess.conns}))
            sess.in_hist = (sess.in_hist + [sess.in_rate])[-HISTORY:]
            sess.out_hist = (sess.out_hist + [sess.out_rate])[-HISTORY:]

        draw(stdscr, sess, shaper)

        key = read_key(stdscr)
        if key == -1:
            continue
        ports = {c.local_port for c in sess.conns}
        if key == ord("q"):
            shaper.release()
            return
        elif key in (curses.KEY_UP, curses.KEY_RIGHT, ord("k"), ord("+"), ord("=")):
            if shaper.rate is None:
                sess.message = "already uncapped"
            else:
                nxt = next((r for r in RATE_STEPS if r > shaper.rate), None)
                if apply_or_report(sess, lambda: shaper.set_rate(nxt, ports)):
                    sess.message = ("cap removed" if nxt is None
                                    else f"cap {rate_label(nxt)}")
        elif key in (curses.KEY_DOWN, curses.KEY_LEFT, ord("j"), ord("-")):
            if shaper.rate is None:
                # Start from what the app is pulling right now, so the first
                # keystroke already bites instead of stepping down from the
                # top of a list it is nowhere near.
                busy = max(sess.in_rate, sess.out_rate) * 8 / 1000
                start = next((r for r in reversed(RATE_STEPS) if r < busy),
                             RATE_STEPS[-1])
            else:
                start = next((r for r in reversed(RATE_STEPS) if r < shaper.rate),
                             RATE_STEPS[0])
            if apply_or_report(sess, lambda: shaper.set_rate(start, ports)):
                sess.message = f"cap {rate_label(shaper.rate)}"
        elif key == ord("0"):
            if apply_or_report(sess, lambda: shaper.set_rate(None, ports)):
                sess.message = "cap removed"
        elif key == ord("x"):
            want = not shaper.blocked
            if apply_or_report(sess, lambda: shaper.set_blocked(want, ports)):
                sess.message = "cut off" if shaper.blocked else "reconnected"
        elif key == ord("e"):
            sess.external_only = not sess.external_only
            sampler.restart(sess.external_only)
            last_seq = -1
            sess.message = ("external interfaces only" if sess.external_only
                            else "including loopback")
        elif key == ord("r"):
            apply_or_report(sess, shaper.release)
            sess.message = "reset to defaults"


def draw(stdscr, sess: Session, shaper: Shaper) -> None:
    stdscr.erase()
    h, w = stdscr.getmaxyx()

    count = len(sess.members)
    header = (f" {sess.name}  ·  pid {sess.pid}  ·  "
              f"{count} process{'' if count == 1 else 'es'} ")
    put(stdscr, 0, 0, header.ljust(w), w, curses.A_REVERSE | curses.A_BOLD)

    graph_w = max(10, w - 26)
    # One ceiling for both graphs so the two directions stay comparable.
    ceiling = max(list(sess.in_hist) + list(sess.out_hist) + [1.0])
    put(stdscr, 2, 2, f"IN  {human_rate(sess.in_rate):>12}", 20, curses.A_BOLD)
    put(stdscr, 2, 22, spark(sess.in_hist, graph_w, ceiling), graph_w)
    put(stdscr, 3, 2, f"{human_bytes(sess.total_in):>16}", 20, curses.A_DIM)
    put(stdscr, 3, 22, bar(sess.in_rate / ceiling, graph_w), graph_w)

    put(stdscr, 5, 2, f"OUT {human_rate(sess.out_rate):>12}", 20, curses.A_BOLD)
    put(stdscr, 5, 22, spark(sess.out_hist, graph_w, ceiling), graph_w)
    put(stdscr, 6, 2, f"{human_bytes(sess.total_out):>16}", 20, curses.A_DIM)
    put(stdscr, 6, 22, bar(sess.out_rate / ceiling, graph_w), graph_w)
    put(stdscr, 7, 2, "since attach · peak "
        f"{human_rate(ceiling)}", w - 4, curses.A_DIM)

    scope = "external" if sess.external_only else "all"
    state = "CUT OFF" if shaper.blocked else "connected"
    knobs = (f"  cap {rate_label(shaper.rate):<10} scope {scope:<9} "
             f"{len(sess.conns):>3} sockets   {state}")
    put(stdscr, 9, 0, knobs.ljust(w), w, curses.A_REVERSE)

    row = 11
    put(stdscr, row, 2, "SOCKETS", w - 4, curses.A_DIM)
    row += 1
    put(stdscr, row, 0,
        f"  {'PID':>7}  {'PROTO':<6} {'IN':>9} {'OUT':>9}  {'STATE':<12} REMOTE",
        w, curses.A_DIM)
    row += 1
    room = max(0, h - row - len(HELP) - 3)
    for conn in sess.conns[:room]:
        line = (f"  {conn.pid:>7}  {conn.proto:<6} {human_bytes(conn.rx):>9} "
                f"{human_bytes(conn.tx):>9}  {conn.state or '—':<12} "
                f"{conn.remote}")
        put(stdscr, row, 0, line, w)
        row += 1
    if len(sess.conns) > room:
        put(stdscr, row, 2, f"… and {len(sess.conns) - room} more", w - 4,
            curses.A_DIM)

    row = h - len(HELP) - 2
    for key, label in HELP:
        if row >= h - 1:
            break
        put(stdscr, row, 2, f"{key:>7}  ", 12, curses.A_BOLD)
        put(stdscr, row, 16, label, w - 17, curses.A_DIM)
        row += 1

    note = sess.message
    if shaper.truncated:
        note = (f"{note} · shaping the {MAX_PORTS} newest sockets, "
                f"{shaper.truncated} unshaped").lstrip(" ·")
    if note:
        put(stdscr, h - 1, 0, f" {note} ".ljust(w), w, curses.A_REVERSE)
    stdscr.refresh()


# ------------------------------------------------------------- self-test


def check() -> int:
    """Exercise the whole pf/dummynet path once and undo it, loudly.

    Worth running before trusting the cap: it proves this machine's pf accepts
    the anchor and the rules, without a TUI in the way.
    """
    if not Shaper.available():
        print("run this with sudo — pf needs root", file=sys.stderr)
        return 1
    for tool in ("nettop", "netstat", "pfctl", "dnctl"):
        found = subprocess.run(["which", tool], capture_output=True).returncode == 0
        print(f"  {'ok ' if found else 'MISSING'}  {tool}")
        if not found:
            return 1

    loaded = subprocess.run(["pfctl", "-s", "Anchors"], capture_output=True,
                            text=True).stdout.split()
    print(f"  anchors currently loaded: {', '.join(loaded) or 'none'}")
    extra = [a for a in loaded if not a.startswith("com.apple")]
    if extra:
        print(f"  note: {', '.join(extra)} was inserted by another service and "
              f"will be dropped when netmon reloads the main ruleset")

    shaper = Shaper()
    try:
        shaper.rate = 512
        # Port 9 is discard: a real rule shape against a port nothing uses.
        shaper.sync({9})
        rules = subprocess.run(["pfctl", "-a", ANCHOR, "-s", "dummynet"],
                               capture_output=True, text=True).stdout.strip()
        pipes = subprocess.run(["dnctl", "pipe", "show"],
                               capture_output=True, text=True).stdout
        print(f"  anchor {ANCHOR} loaded {len(rules.splitlines())} dummynet rules")
        for line in rules.splitlines():
            print(f"      {line.strip()}")
        ok = str(PIPE_IN) in pipes and str(PIPE_OUT) in pipes
        print(f"  {'ok ' if ok else 'FAILED'}  pipes {PIPE_IN}/{PIPE_OUT} configured")
        if not rules or not ok:
            return 1
    except ShaperError as exc:
        print(f"  FAILED  {exc}", file=sys.stderr)
        return 1
    finally:
        shaper.release()
    left = subprocess.run(["pfctl", "-a", ANCHOR, "-s", "dummynet"],
                          capture_output=True, text=True).stdout.strip()
    print(f"  {'ok ' if not left else 'FAILED'}  torn down cleanly")
    return 0 if not left else 1


# ------------------------------------------------------------- entrypoint


def resolve(target: str) -> int | None:
    if target.isdigit():
        return int(target)
    procs = snapshot()
    matches = [p for p in procs.values()
               if target.lower() in short_name(p.comm).lower()]
    if not matches:
        found = subprocess.run(["pgrep", "-i", "-f", target],
                               capture_output=True, text=True).stdout.split()
        matches = [procs[int(pid)] for pid in found if int(pid) in procs]
    if not matches:
        return None
    # Prefer the application over its helpers: the tree is what we monitor.
    # A name like "Chrome" matches dozens of helpers, so take the root that
    # the most of them share rather than whichever happened to match first.
    roots: dict[int, int] = {}
    for proc in matches:
        root = tree_root(procs, proc.pid)
        roots[root] = roots.get(root, 0) + 1
    return max(roots.items(), key=lambda kv: (kv[1], -kv[0]))[0]


def main() -> int:
    ap = argparse.ArgumentParser(
        description="Watch and shape an app's network use.")
    ap.add_argument("target", nargs="?", help="pid or partial process name")
    ap.add_argument("--list", action="store_true",
                    help="list the top network users and exit")
    ap.add_argument("--check", action="store_true",
                    help="verify the pf/dummynet plumbing and exit (needs sudo)")
    ap.add_argument("--all-interfaces", action="store_true",
                    help="include loopback traffic, which is usually noise")
    args = ap.parse_args()

    if args.check:
        return check()

    # A terminal closing sends SIGHUP and a `kill` sends SIGTERM; neither runs
    # atexit on its own, which is how nettop used to get stranded. Turn them
    # into a normal exit so the registered teardown actually runs.
    def _bail(signum, _frame):
        sys.exit(128 + signum)
    for _sig in (signal.SIGTERM, signal.SIGHUP):
        try:
            signal.signal(_sig, _bail)
        except (ValueError, OSError):
            pass

    stale = sweep_orphans()
    if stale:
        print(f"cleaned up {stale} stranded nettop sampler(s) from an "
              f"earlier run", file=sys.stderr)

    sampler = Sampler(external_only=not args.all_interfaces)
    shaper = Shaper()
    atexit.register(shaper.release)
    atexit.register(sampler.stop)
    sampler.start()

    if args.list:
        deadline = time.monotonic() + 6   # two samples plus nettop's startup
        while sampler.seq() == 0 and time.monotonic() < deadline:
            time.sleep(0.1)
        rows = top_talkers(sampler, 40)
        if not rows:
            print("no traffic seen in the sample window", file=sys.stderr)
        print(f"{'PID':>8} {'IN':>12} {'OUT':>12}  NAME")
        for proc, rx, tx in rows:
            print(f"{proc.pid:>8} {human_rate(rx):>12} {human_rate(tx):>12}  "
                  f"{short_name(proc.comm)}")
        sampler.stop()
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

    try:
        def run(stdscr):
            target = pid if pid is not None else pick(stdscr, sampler)
            if target is None:
                return
            monitor(stdscr, target, sampler, shaper)
        curses.wrapper(run)
    finally:
        shaper.release()
        sampler.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
