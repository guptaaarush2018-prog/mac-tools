#!/usr/bin/env python3
"""
memsweep - find the memory you're wasting, and get it back.

memguard reacts when the Mac is about to run out. memsweep is the routine
cleanup before that: it shows where your 16 GB went and offers fixes, one by one.

  * leftovers     dev processes whose parent died (dev servers, headless
                  browsers, watchers): nothing is using them any more
  * idle servers  local dev servers that have done nothing for a while
  * parked memory long-running apps holding gigabytes in swap/compression;
                  a restart hands it back (Chrome and VS Code restore windows)
  * AI models     Ollama models still loaded in RAM

Usage:
    ./memsweep.py            # report, then pick what to clean
    ./memsweep.py --report   # report only
    ./memsweep.py --auto     # clean leftovers only, no questions (for cron/launchd)
    ./memsweep.py --json     # machine-readable findings

Nothing outside your own user is touched, the app in front is never touched,
and nothing but leftovers is cleaned without asking. Stdlib only.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import re
import shutil
import signal
import struct
import subprocess
import sys
import time
from dataclasses import dataclass, field, asdict

GB = 1024 ** 3
MB = 1024 ** 2

SAMPLE_SECONDS = 2.0          # CPU sample window
IDLE_CPU = 0.01               # under 1% of a core during the sample = idle
IDLE_SERVER_MIN_AGE = 30 * 60 # a dev server must be this old to count as idle
PARKED_MIN = 1 * GB           # restart suggestions start here
APP_MIN = 1 * GB              # only apps this big get restart suggestions

# Executables that are dev tooling: safe to call "leftover" when orphaned.
DEV_NAMES = re.compile(
    r'^(node|nodejs|deno|bun|python[0-9.]*|Python|ruby|java|esbuild|vite|'
    r'tsserver|webpack|npm|npx|pnpm|yarn|uvicorn|gunicorn|flask|rojo|'
    r'cargo|rustc|go|air|nodemon|turbo|next-server|'
    r'Google Chrome for Testing|Chromium|chrome-headless-shell|chrome|'
    r'Google Chrome for Testing Helper.*|Chromium Helper.*)$')
AUTOMATION_PATH = re.compile(r'/(\.cache/puppeteer|ms-playwright|chrome-for-testing|chromium)/', re.I)

# Apps that reopen where you left off; restart is cheap for these.
RESTORES = {'Google Chrome': 'tabs come back (if "Continue where you left off" is on, or ⌘⇧T)',
            'Visual Studio Code': 'windows and unsaved files come back',
            'Discord': 'nothing to lose', 'Slack': 'nothing to lose', 'Spotify': 'nothing to lose',
            'Arc': 'tabs come back', 'Safari': 'windows come back', 'Microsoft Teams': 'nothing to lose'}


# ---------------------------------------------------------------- measuring

class _Timebase(ctypes.Structure):
    _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]

_libproc = None
_ns_per_tick = 1.0


def rusage(pid):
    """(cpu_ns, resident_bytes, footprint_bytes) from proc_pid_rusage, or None.

    Footprint is Activity Monitor's Memory column: it includes compressed and
    swapped pages. footprint - resident is roughly what's parked out of RAM.
    """
    global _libproc, _ns_per_tick
    try:
        if _libproc is None:
            _libproc = ctypes.CDLL('/usr/lib/libproc.dylib')
            tb = _Timebase()
            ctypes.CDLL('/usr/lib/libSystem.dylib').mach_timebase_info(ctypes.byref(tb))
            _ns_per_tick = tb.numer / tb.denom
        buf = ctypes.create_string_buffer(512)
        if _libproc.proc_pid_rusage(ctypes.c_int(pid), ctypes.c_int(2), buf) != 0:
            return None
        user, system = struct.unpack_from('<QQ', buf.raw, 16)
        resident, footprint = struct.unpack_from('<QQ', buf.raw, 64)
        return (user + system) * _ns_per_tick, resident, footprint
    except OSError:
        return None


@dataclass
class Proc:
    pid: int
    ppid: int
    uid: int
    age: int            # seconds
    exe: str            # full executable path (or argv0)
    args: str
    cpu_ns: float = 0
    resident: int = 0
    footprint: int = 0
    cpu: float = 0      # cores used during the sample

    @property
    def name(self):
        return os.path.basename(self.exe)

    @property
    def parked(self):
        return max(0, self.footprint - self.resident)


def parse_etime(s: str) -> int:
    """ps etime '[[dd-]hh:]mm:ss' -> seconds."""
    days = 0
    if '-' in s:
        d, s = s.split('-', 1)
        days = int(d)
    parts = [int(p) for p in s.split(':')]
    while len(parts) < 3:
        parts.insert(0, 0)
    h, m, sec = parts
    return days * 86400 + h * 3600 + m * 60 + sec


def _ps(column):
    """{pid: value} for one ps column; asked separately because paths contain spaces."""
    out = subprocess.run(['ps', '-axww', '-o', f'pid=,{column}='], capture_output=True, text=True).stdout
    rows = {}
    for line in out.splitlines():
        pid, _, value = line.strip().partition(' ')
        if pid.isdigit():
            rows[int(pid)] = value.strip()
    return rows


def list_processes() -> list[Proc]:
    out = subprocess.run(['ps', '-axww', '-o', 'pid=,ppid=,uid=,etime='], capture_output=True, text=True).stdout
    comm, args = _ps('comm'), _ps('args')
    procs = []
    for line in out.splitlines():
        f = line.split()
        if len(f) != 4 or not f[0].isdigit():
            continue
        pid = int(f[0])
        exe = comm.get(pid, '')
        procs.append(Proc(pid, int(f[1]), int(f[2]), parse_etime(f[3]), exe, args.get(pid, exe)))
    return procs


def measure(procs: list[Proc], seconds=SAMPLE_SECONDS):
    """Fill memory and a CPU sample for every process we can read."""
    first = {}
    for p in procs:
        r = rusage(p.pid)
        if r:
            first[p.pid] = r[0]
    time.sleep(seconds)
    for p in procs:
        r = rusage(p.pid)
        if r:
            p.cpu_ns, p.resident, p.footprint = r
            if p.pid in first:
                p.cpu = max(0.0, (r[0] - first[p.pid]) / 1e9 / seconds)


def app_name(exe: str) -> str:
    """Outermost .app bundle name, else the executable name."""
    m = re.search(r'/([^/]+)\.app/', exe + '/')
    return m.group(1) if m else os.path.basename(exe)


def sysctl(name):
    return subprocess.run(['sysctl', '-n', name], capture_output=True, text=True).stdout.strip()


def system_state():
    swap = sysctl('vm.swapusage')
    used = re.search(r'used = ([\d.]+)M', swap)
    total = re.search(r'total = ([\d.]+)M', swap)
    level = {'1': 'normal', '2': 'warning', '4': 'critical'}.get(sysctl('kern.memorystatus_vm_pressure_level'), '?')
    boot = re.search(r'sec = (\d+)', sysctl('kern.boottime'))
    vm = subprocess.run(['vm_stat'], capture_output=True, text=True).stdout
    page = int(re.search(r'page size of (\d+)', vm).group(1))
    def pages(label):
        m = re.search(label + r':\s+(\d+)', vm)
        return int(m.group(1)) * page if m else 0
    return {
        'ram': int(sysctl('hw.memsize') or 0),
        'swap_used': float(used.group(1)) * MB if used else 0,
        'swap_total': float(total.group(1)) * MB if total else 0,
        'pressure': level,
        'uptime': time.time() - int(boot.group(1)) if boot else 0,
        'wired': pages('Pages wired down'),
        'compressed': pages('Pages occupied by compressor'),
        'app': pages('Anonymous pages') - pages('Pages purgeable'),
        'cached': pages('File-backed pages'),
        'free': pages('Pages free'),
    }


def launchd_pids() -> set[int]:
    out = subprocess.run(['launchctl', 'list'], capture_output=True, text=True).stdout
    return {int(l.split()[0]) for l in out.splitlines()[1:] if l.split() and l.split()[0].isdigit()}


def listening_pids() -> dict[int, list[str]]:
    out = subprocess.run(['lsof', '-nP', '-iTCP', '-sTCP:LISTEN', '-F', 'pn'],
                         capture_output=True, text=True).stdout
    ports, pid = {}, None
    for line in out.splitlines():
        if line.startswith('p'):
            pid = int(line[1:])
        elif line.startswith('n') and pid is not None:
            port = line.rsplit(':', 1)[-1]
            ports.setdefault(pid, [])
            if port not in ports[pid]:
                ports[pid].append(port)
    return ports


def frontmost_pid():
    out = subprocess.run('lsappinfo info -only pid "$(lsappinfo front)"', shell=True,
                         capture_output=True, text=True).stdout
    m = re.search(r'pid\s*=\s*(\d+)', out)
    return int(m.group(1)) if m else None


def ollama_models():
    if not shutil.which('ollama'):
        return []
    try:
        out = subprocess.run(['ollama', 'ps'], capture_output=True, text=True, timeout=5).stdout
    except (subprocess.TimeoutExpired, OSError):
        return []
    models = []
    for line in out.splitlines()[1:]:
        m = re.match(r'(\S+)\s+\S+\s+([\d.]+)\s*(GB|MB)', line)
        if m:
            models.append((m.group(1), float(m.group(2)) * (GB if m.group(3) == 'GB' else MB)))
    return models


# ---------------------------------------------------------------- deciding

@dataclass
class Finding:
    kind: str              # leftover | idle-server | restart | model
    title: str
    detail: str
    bytes: int
    pids: list[int] = field(default_factory=list)
    app: str = ''
    safe: bool = False     # cleaned by --auto / "safe"
    command: str = ''      # for model unloads
    manual: bool = False   # shown, but you do it yourself


def descendants(pid, children):
    out, stack = [], [pid]
    while stack:
        p = stack.pop()
        out.append(p)
        stack.extend(children.get(p, []))
    return out


def protected_pids(procs: list[Proc], me: int) -> set[int]:
    """This process and its ancestors: never offer to kill our own terminal."""
    by_pid = {p.pid: p for p in procs}
    out, p = set(), me
    while p and p not in out:
        out.add(p)
        p = by_pid[p].ppid if p in by_pid else 0
    return out


def is_dev(p: Proc) -> bool:
    return bool(DEV_NAMES.match(p.name)) or bool(AUTOMATION_PATH.search(p.exe))


def browser_alive(helper: Proc, procs) -> bool:
    """Is a browser from the same install (the folder holding its .app) still running?"""
    root = helper.exe.split('.app/')[0].rsplit('/', 1)[0]
    return any(p.pid != helper.pid and p.exe.startswith(root) and 'crashpad' not in p.name for p in procs)


def find_leftovers(procs, uid, agents, protected, children, by_pid):
    """Dev processes whose parent died (reparented to launchd) and aren't launchd jobs."""
    found = []
    for p in procs:
        if p.uid != uid or p.ppid != 1 or p.pid in agents or p.pid in protected:
            continue
        if not is_dev(p):
            continue
        if 'crashpad' in p.name and browser_alive(p, procs):
            continue  # crash reporters detach on purpose and live as long as their browser
        tree = descendants(p.pid, children)
        size = sum(by_pid[t].footprint for t in tree if t in by_pid)
        label = 'crash reporter' if 'crashpad' in p.name else \
                'headless browser' if AUTOMATION_PATH.search(p.exe) else p.name
        found.append(Finding('leftover', f'{label} with no parent (pid {p.pid})',
                             short_cmd(p.args), size, tree, safe=True))
    return found


def find_idle_servers(procs, uid, ports, protected, children, by_pid, taken):
    found = []
    for p in procs:
        if p.uid != uid or p.pid in protected or p.pid in taken or p.pid not in ports:
            continue
        if not DEV_NAMES.match(p.name) or AUTOMATION_PATH.search(p.exe):
            continue
        if p.age < IDLE_SERVER_MIN_AGE:
            continue
        tree = descendants(p.pid, children)
        if sum(by_pid[t].cpu for t in tree if t in by_pid) >= IDLE_CPU:
            continue
        size = sum(by_pid[t].footprint for t in tree if t in by_pid)
        found.append(Finding('idle-server',
                             f'{p.name} on port {", ".join(ports[p.pid][:3])}, idle, up {human_age(p.age)}',
                             short_cmd(p.args), size, tree))
    return found


def group_apps(procs, uid):
    apps = {}
    for p in procs:
        if p.uid != uid or not p.footprint:
            continue
        apps.setdefault(app_name(p.exe), []).append(p)
    return apps


def find_restarts(apps, front_pid, by_pid, protected=frozenset()):
    found = []
    front_app = app_name(by_pid[front_pid].exe) if front_pid in by_pid else None
    for name, ps in apps.items():
        if '.app/' not in ps[0].exe + '/' or AUTOMATION_PATH.search(ps[0].exe):
            continue
        total = sum(p.footprint for p in ps)
        parked = sum(p.parked for p in ps)
        if total < APP_MIN or parked < PARKED_MIN:
            continue
        age = max(p.age for p in ps)
        note = RESTORES.get(name, 'check for unsaved work first')
        extra = ''
        if name == 'Google Chrome':
            tabs = sum(1 for p in ps if '--type=renderer' in p.args and '--extension-process' not in p.args)
            extra = f', ~{tabs} tabs/renderers'
        manual = name == front_app or any(p.pid in protected for p in ps)
        if manual:
            note = "you're using it right now: restart it yourself when convenient"
        found.append(Finding('restart',
                             f'Restart {name}: ~{gb(parked)} of its {gb(total)} is parked in swap/compression',
                             f'open {human_age(age)}{extra}; {note}', parked, app=name, manual=manual))
    return sorted(found, key=lambda f: -f.bytes)


def find_models(models):
    return [Finding('model', f'Ollama model {n} loaded in memory', 'unloads now, reloads on next use',
                    int(size), command=f'ollama stop {n}') for n, size in models]


def short_cmd(args, width=90):
    home = os.path.expanduser('~')
    s = args.replace(home, '~')
    s = re.sub(r'/private/tmp/claude-\d+/[^ ]*?/([^/ ]+)( |$)', r'…/\1\2', s)
    return s if len(s) <= width else s[:width - 1] + '…'


def human_age(sec):
    if sec >= 86400:
        return f'{sec // 86400}d {sec % 86400 // 3600}h'
    if sec >= 3600:
        return f'{sec // 3600}h {sec % 3600 // 60}m'
    return f'{sec // 60}m'


def gb(n):
    return f'{n / GB:.1f} GB' if n >= GB / 10 else f'{n / MB:.0f} MB'


def survey():
    me = os.getpid()
    uid = os.getuid()
    procs = list_processes()
    measure(procs)
    by_pid = {p.pid: p for p in procs}
    children = {}
    for p in procs:
        children.setdefault(p.ppid, []).append(p.pid)
    protected = protected_pids(procs, me)
    front = frontmost_pid()
    if front:
        protected |= set(descendants(front, children))
    leftovers = find_leftovers(procs, uid, launchd_pids(), protected, children, by_pid)
    taken = {pid for f in leftovers for pid in f.pids}
    findings = (leftovers
                + find_idle_servers(procs, uid, listening_pids(), protected, children, by_pid, taken)
                + find_models(ollama_models())
                + find_restarts(group_apps(procs, uid), front, by_pid, protected))
    apps = sorted(((sum(p.footprint for p in ps), n) for n, ps in group_apps(procs, uid).items()), reverse=True)
    return system_state(), apps, findings, by_pid


# ---------------------------------------------------------------- acting

def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def stop_tree(pids, grace=5.0):
    """SIGTERM children-last-first, then SIGKILL whatever is left."""
    for pid in reversed(pids):
        try:
            os.kill(pid, signal.SIGTERM)
        except (ProcessLookupError, PermissionError):
            pass
    deadline = time.time() + grace
    while time.time() < deadline and any(alive(p) for p in pids):
        time.sleep(0.2)
    for pid in pids:
        if alive(pid):
            try:
                os.kill(pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass


def restart_app(name, timeout=30):
    subprocess.run(['osascript', '-e', f'tell application "{name}" to quit'], capture_output=True)
    deadline = time.time() + timeout
    while time.time() < deadline:
        r = subprocess.run(['pgrep', '-xq', name])
        if r.returncode != 0:
            break
        time.sleep(0.5)
    else:
        return False  # it asked to save something, or refused; leave it to the user
    time.sleep(1)
    subprocess.run(['open', '-a', name])
    return True


def apply(f: Finding) -> str:
    if f.manual:
        return 'left for you (in use)'
    if f.kind in ('leftover', 'idle-server'):
        stop_tree(f.pids)
        return 'stopped'
    if f.kind == 'model':
        subprocess.run(f.command.split(), capture_output=True)
        return 'unloaded'
    if f.kind == 'restart':
        return 'restarted' if restart_app(f.app) else 'still open (it may be asking you to save something)'
    return 'skipped'


# ---------------------------------------------------------------- showing

class C:
    on = sys.stdout.isatty() and not os.environ.get('NO_COLOR')
    @staticmethod
    def w(code, s): return f'\033[{code}m{s}\033[0m' if C.on else s
    dim = staticmethod(lambda s: C.w('2', s))
    bold = staticmethod(lambda s: C.w('1', s))
    red = staticmethod(lambda s: C.w('31', s))
    yellow = staticmethod(lambda s: C.w('33', s))
    green = staticmethod(lambda s: C.w('32', s))
    cyan = staticmethod(lambda s: C.w('36', s))
    mag = staticmethod(lambda s: C.w('35', s))


def bar(fraction, width=28, color=C.cyan):
    fraction = max(0.0, min(1.0, fraction))
    full = int(fraction * width)
    part = ' ▏▎▍▌▋▊▉'[int((fraction * width - full) * 8)]
    return color('█' * full + (part if full < width else '')) + C.dim('·' * (width - full - (1 if full < width else 0)))


def render(state, apps, findings):
    ram = state['ram'] or 16 * GB
    pressure = {'normal': C.green, 'warning': C.yellow, 'critical': C.red}.get(state['pressure'], C.dim)
    swap_frac = state['swap_used'] / state['swap_total'] if state['swap_total'] else 0
    print()
    print(C.bold('  memsweep') + C.dim(f'  ·  {ram / GB:.0f} GB Mac  ·  up {human_age(int(state["uptime"]))}'))
    print()
    print(f'  pressure  {pressure(state["pressure"])}')
    print(f'  apps      {bar(state["app"] / ram)}  {gb(state["app"])}')
    print(f'  wired     {bar(state["wired"] / ram, color=C.mag)}  {gb(state["wired"])}  {C.dim("(macOS itself, GPU)")}')
    print(f'  squeezed  {bar(state["compressed"] / ram, color=C.yellow)}  {gb(state["compressed"])}  {C.dim("(compressed in RAM)")}')
    swap_col = C.red if swap_frac > .8 else C.yellow if swap_frac > .5 else C.green
    print(f'  swap      {bar(swap_frac, color=swap_col)}  {gb(state["swap_used"])} of {gb(state["swap_total"])} {C.dim("(on disk: slow)")}')
    print()
    print(C.bold('  where it went'))
    top = apps[:8]
    biggest = top[0][0] if top else 1
    for size, name in top:
        print(f'  {name[:24]:<24} {bar(size / biggest, 20)}  {gb(size)}')
    print()
    if not findings:
        print(C.green('  Nothing to sweep. ') + C.dim('No leftovers, no idle servers, nothing worth restarting.'))
        print()
        return
    total = sum(f.bytes for f in findings)
    print(C.bold('  what you can get back') + C.dim(f'  (up to ~{gb(total)})'))
    for i, f in enumerate(findings, 1):
        tag = C.green('✓ safe ') if f.safe else C.yellow(' you  ') + ' ' if f.manual else C.dim('  ask  ')
        print(f'  {C.bold(str(i)):>3}  {tag} {f.title}  {C.cyan(gb(f.bytes))}')
        print(f'              {C.dim(f.detail)}')
    print()
    if state['swap_used'] > 4 * GB and state['pressure'] == 'normal':
        print(C.dim('  Swap stays full after a crunch until the apps holding it restart. That is'))
        print(C.dim('  what the "Restart" lines are for; a full reboot clears all of it.'))
        print()


def parse_choice(text, n, findings):
    text = text.strip().lower()
    if not text or text in ('q', 'n', 'no'):
        return []
    if text in ('safe', 's'):
        return [i for i, f in enumerate(findings) if f.safe]
    if text in ('all', 'a'):
        return list(range(n))
    picks = []
    for tok in re.split(r'[\s,]+', text):
        if '-' in tok:
            a, b = tok.split('-', 1)
            if a.isdigit() and b.isdigit():
                picks.extend(range(int(a) - 1, int(b)))
        elif tok.isdigit():
            picks.append(int(tok) - 1)
    return sorted({p for p in picks if 0 <= p < n})


def main(argv=None):
    ap = argparse.ArgumentParser(description='Find wasted memory and get it back.')
    ap.add_argument('--report', action='store_true', help='report only, change nothing')
    ap.add_argument('--auto', action='store_true', help='clean leftovers only, no questions')
    ap.add_argument('--json', action='store_true', help='print findings as JSON')
    args = ap.parse_args(argv)

    state, apps, findings, _ = survey()

    if args.json:
        print(json.dumps({'state': state, 'apps': [{'app': n, 'bytes': b} for b, n in apps],
                          'findings': [asdict(f) for f in findings]}, indent=2))
        return 0

    if args.auto:
        safe = [f for f in findings if f.safe]
        for f in safe:
            print(f'{time.strftime("%Y-%m-%d %H:%M:%S")} {apply(f)}: {f.title} ({gb(f.bytes)}) {f.detail}')
        return 0

    render(state, apps, findings)
    if args.report or not findings or not sys.stdin.isatty():
        return 0
    try:
        text = input(C.bold('  Clean which? ') + C.dim('numbers (1 3, 2-4), "safe", "all", or Enter to skip: '))
    except (EOFError, KeyboardInterrupt):
        print()
        return 0
    picks = parse_choice(text, len(findings), findings)
    freed = 0
    for i in picks:
        f = findings[i]
        result = apply(f)
        ok = result in ('stopped', 'unloaded', 'restarted')
        freed += f.bytes if ok else 0
        print(f'  {C.green("✓") if ok else C.yellow("…")} {f.title}: {result}')
    if picks:
        print()
        print(C.bold(f'  freed about {gb(freed)}') + C.dim('  (restarts free swap gradually as apps settle)'))
        print()
    return 0


if __name__ == '__main__':
    sys.exit(main())
