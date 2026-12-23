"""Tests for memsweep. Run: python3 -m pytest test_memsweep.py  (or python3 test_memsweep.py)"""
import os, subprocess, sys, time, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import memsweep as m
from memsweep import Proc, GB

UID = os.getuid()
CFT = '/Users/x/.cache/puppeteer/chrome/mac/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing'
CRASHPAD = '/Users/x/.cache/puppeteer/chrome/mac/chrome-mac-arm64/Google Chrome for Testing.app/Contents/Frameworks/X.framework/Helpers/chrome_crashpad_handler'


def proc(pid, ppid=1, exe='/opt/homebrew/bin/node', args=None, uid=UID, age=3600, fp=100 * 1024 ** 2, res=None, cpu=0.0):
    return Proc(pid, ppid, uid, age, exe, args or exe, footprint=fp, resident=fp if res is None else res, cpu=cpu)


def index(procs):
    children = {}
    for p in procs:
        children.setdefault(p.ppid, []).append(p.pid)
    return children, {p.pid: p for p in procs}


class Parsing(unittest.TestCase):
    def test_etime(self):
        self.assertEqual(m.parse_etime('05:17'), 317)
        self.assertEqual(m.parse_etime('06:40:57'), 6 * 3600 + 40 * 60 + 57)
        self.assertEqual(m.parse_etime('12-22:19:25'), 12 * 86400 + 22 * 3600 + 19 * 60 + 25)

    def test_app_name_uses_outermost_bundle(self):
        self.assertEqual(m.app_name('/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Renderer).app/Contents/MacOS/Code Helper (Renderer)'), 'Visual Studio Code')
        self.assertEqual(m.app_name('/opt/homebrew/bin/node'), 'node')

    def test_choice(self):
        fs = [m.Finding('leftover', 'a', '', 1, safe=True), m.Finding('restart', 'b', '', 1), m.Finding('leftover', 'c', '', 1, safe=True)]
        self.assertEqual(m.parse_choice('', 3, fs), [])
        self.assertEqual(m.parse_choice('safe', 3, fs), [0, 2])
        self.assertEqual(m.parse_choice('1, 3', 3, fs), [0, 2])
        self.assertEqual(m.parse_choice('2-3 9', 3, fs), [1, 2])
        self.assertEqual(m.parse_choice('all', 3, fs), [0, 1, 2])


class Leftovers(unittest.TestCase):
    def find(self, procs, agents=(), protected=()):
        children, by_pid = index(procs)
        return m.find_leftovers(procs, UID, set(agents), set(protected), children, by_pid)

    def test_orphaned_node_with_children_is_a_leftover_with_its_tree(self):
        procs = [proc(10, args='node server.js'), proc(11, ppid=10, exe='/opt/homebrew/bin/esbuild')]
        [f] = self.find(procs)
        self.assertTrue(f.safe)
        self.assertEqual(sorted(f.pids), [10, 11])
        self.assertEqual(f.bytes, 200 * 1024 ** 2)

    def test_not_a_leftover(self):
        cases = {
            'parent alive': [proc(10, ppid=500)],
            'other user': [proc(10, uid=UID + 1)],
            'not dev tooling': [proc(10, exe='/Applications/Notes.app/Contents/MacOS/Notes')],
        }
        for why, procs in cases.items():
            with self.subTest(why):
                self.assertEqual(self.find(procs), [])
        self.assertEqual(self.find([proc(10)], agents=[10]), [], 'launchd agent')
        self.assertEqual(self.find([proc(10)], protected=[10]), [], 'our own ancestry')

    def test_orphaned_automation_browser_is_a_leftover(self):
        [f] = self.find([proc(10, exe=CFT)])
        self.assertIn('headless browser', f.title)

    def test_crash_reporter_of_live_browser_is_not(self):
        live = [proc(9, ppid=500, exe=CFT), proc(10, exe=CRASHPAD)]
        self.assertEqual(self.find(live), [])
        [f] = self.find([proc(10, exe=CRASHPAD)])
        self.assertIn('crash reporter', f.title)


class IdleServers(unittest.TestCase):
    def find(self, procs, ports):
        children, by_pid = index(procs)
        return m.find_idle_servers(procs, UID, ports, set(), children, by_pid, set())

    def test_old_quiet_dev_server(self):
        [f] = self.find([proc(10, ppid=500, age=7200)], {10: ['3000']})
        self.assertIn('port 3000', f.title)
        self.assertFalse(f.safe, 'idle servers always ask')

    def test_busy_young_or_portless_servers_are_left_alone(self):
        self.assertEqual(self.find([proc(10, ppid=500, cpu=0.3)], {10: ['3000']}), [])
        self.assertEqual(self.find([proc(10, ppid=500, age=60)], {10: ['3000']}), [])
        self.assertEqual(self.find([proc(10, ppid=500)], {}), [])


class Restarts(unittest.TestCase):
    CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

    def test_app_with_lots_of_parked_memory(self):
        ps = [proc(10, exe=self.CHROME, fp=5 * GB, res=2 * GB)]
        [f] = m.find_restarts({'Google Chrome': ps}, None, {10: ps[0]})
        self.assertEqual(f.bytes, 3 * GB)
        self.assertFalse(f.manual)

    def test_app_in_use_is_manual(self):
        ps = [proc(10, exe=self.CHROME, fp=5 * GB, res=2 * GB)]
        [f] = m.find_restarts({'Google Chrome': ps}, 10, {10: ps[0]})
        self.assertTrue(f.manual)
        self.assertEqual(m.apply(f), 'left for you (in use)')
        [f] = m.find_restarts({'Google Chrome': ps}, None, {10: ps[0]}, protected={10})
        self.assertTrue(f.manual)

    def test_mostly_resident_app_is_not_suggested(self):
        ps = [proc(10, exe=self.CHROME, fp=5 * GB, res=4.5 * GB)]
        self.assertEqual(m.find_restarts({'Google Chrome': ps}, None, {10: ps[0]}), [])


class RealOrphan(unittest.TestCase):
    """Starts a real orphaned node process and checks memsweep finds and stops it."""

    @unittest.skipUnless(subprocess.run(['which', 'node'], capture_output=True).returncode == 0, 'needs node')
    def test_find_and_stop(self):
        marker = f'memsweep-test-{os.getpid()}'
        # Double fork: the shell exits, so node is reparented to launchd like a real leftover.
        subprocess.run(['sh', '-c', f'node -e "setInterval(()=>{{}},1000)" {marker} >/dev/null 2>&1 &'])
        time.sleep(1)
        pid = int(subprocess.run(['pgrep', '-f', marker], capture_output=True, text=True).stdout.split()[0])
        try:
            _, _, findings, _ = m.survey()
            mine = [f for f in findings if pid in f.pids]
            self.assertEqual(len(mine), 1)
            self.assertTrue(mine[0].safe)
            self.assertEqual(m.apply(mine[0]), 'stopped')
            self.assertFalse(m.alive(pid))
        finally:
            if m.alive(pid):
                os.kill(pid, 9)


if __name__ == '__main__':
    unittest.main()
