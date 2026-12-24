#!/usr/bin/env python3
"""Regression tests for the temporary files of tests/web/run.py (spec 10.1).

Runs the real runner with a temporary HOME and stand-in browsers selected through
BROWSERS. The stand-ins record a readiness marker, write into the profile they are
given, and may leave a child behind. The tests signal only the runner, or let a
launcher exit, then check the runner's status, its browser group, the launch
count, the directories it owns and a neighbouring sentinel.

The tests also clean up their own processes and directories after every scenario,
even when the runner under test is broken and leaves them behind.
"""
import json, os, shutil, signal, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
RUNNER = os.path.join(HERE, "run.py")
READY_TIMEOUT = 20
EXIT_TIMEOUT = 35
SENTINEL = "a neighbour's sentinel survives\n"

STANDIN = r'''#!/usr/bin/env python3
import json, os, signal, subprocess, sys, time, urllib.parse, urllib.request

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
cfg = json.load(open(os.path.join(here, "config.json"), encoding="utf-8"))
state = cfg["state"]

def write_json(path, data):
	tmp = path + ".tmp"
	with open(tmp, "w", encoding="utf-8") as f: json.dump(data, f)
	os.replace(tmp, path)

if len(sys.argv) > 1 and sys.argv[1] == "--child":
	kind, profile, marker = sys.argv[2], sys.argv[3], sys.argv[4]
	if kind == "late":
		time.sleep(float(cfg.get("late_delay", 0.5)))
		os.makedirs(profile, exist_ok=True)
		with open(os.path.join(profile, "late.txt"), "w", encoding="utf-8") as f: f.write("written after the launcher exited\n")
		with open(marker, "w", encoding="utf-8") as f: f.write(str(os.getpid()))
	while True: time.sleep(1)

name = os.path.basename(sys.argv[0])
args = sys.argv[1:]
url = args[-1]
profile = None
for i, a in enumerate(args):
	if a.startswith("--user-data-dir="): profile = a.split("=", 1)[1]
	elif a == "--profile" and i + 1 < len(args): profile = args[i + 1]
if profile is None: sys.exit("stand-in: no profile argument")
os.makedirs(profile, exist_ok=True)
with open(os.path.join(profile, "owned.txt"), "w", encoding="utf-8") as f: f.write(name + "\n")

info = {"browser": name, "url": url, "pid": os.getpid(), "pgid": os.getpgrp(), "sid": os.getsid(0), "profile": profile, "temp_dir": os.path.dirname(profile)}
if url.startswith("file://"):
	path = urllib.parse.unquote(urllib.parse.urlparse(url).path)
	if "/web/index.html" in path: info["copy_dir"] = path.split("/web/index.html", 1)[0]

if url.startswith("http://") and cfg.get("http") == "complete":
	info["kind"] = "http"
	write_json(os.path.join(state, f"launch-{name}-{os.getpid()}.json"), info)
	if cfg.get("shutdown") == "delayed":
		def shutdown(signum, frame):
			with open(os.path.join(state, f"shutdown-{os.getpid()}.started"), "w", encoding="utf-8") as f: f.write("started")
			time.sleep(float(cfg.get("shutdown_delay", 0.5)))
			os.makedirs(profile, exist_ok=True)
			with open(os.path.join(profile, "late-during-shutdown.txt"), "w", encoding="utf-8") as f: f.write("written while the browser was shutting down\n")
			with open(os.path.join(state, f"shutdown-{os.getpid()}.finished"), "w", encoding="utf-8") as f: f.write("finished")
			os._exit(0)
		signal.signal(signal.SIGTERM, shutdown)
	req = urllib.request.Request(url.split("/test.html", 1)[0] + "/result", data=json.dumps({"passed": 1, "failures": []}).encode(), headers={"Content-Type": "application/json"}, method="POST")
	urllib.request.urlopen(req, timeout=10).read()
	time.sleep(60)

if url.startswith("file://") and cfg.get("file") == "child-outlives":
	marker = os.path.join(state, f"late-{os.getpid()}.ready")
	child = subprocess.Popen([sys.executable, os.path.abspath(sys.argv[0]), "--child", "late", profile, marker])
	info.update(kind="file", child=child.pid)
	write_json(os.path.join(state, f"launch-{name}-{os.getpid()}.json"), info)
	sys.exit(0)

child = subprocess.Popen([sys.executable, os.path.abspath(sys.argv[0]), "--child", "hold", profile, os.path.join(state, "unused")])
info.update(kind="hold", child=child.pid)
write_json(os.path.join(state, f"launch-{name}-{os.getpid()}.json"), info)
while True: time.sleep(1)
'''


def scenario_processes(scenario):
	"""Live stand-in processes with this scenario's exact stand-in script path in argv."""
	found = []
	for entry in os.listdir("/proc"):
		if not entry.isdigit(): continue
		try:
			argv = open(f"/proc/{entry}/cmdline", "rb").read().split(b"\0")
			if not scenario.scripts.intersection(argv): continue
			stat = open(f"/proc/{entry}/stat", "rb").read()
			state = stat.rsplit(b")", 1)[1].split()[0]
		except (OSError, IndexError): continue
		if state != b"Z": found.append((int(entry), b" ".join(a for a in argv if a).decode("utf-8", "replace")))
	return found


def wait_until(predicate, timeout):
	end = time.monotonic() + timeout
	while time.monotonic() < end:
		if predicate(): return True
		time.sleep(0.05)
	return predicate()


def proc_available():
	"""The tests inspect /proc for their own stand-in processes; other systems skip before making directories."""
	try:
		open("/proc/self/stat", "rb").read()
		open("/proc/self/cmdline", "rb").read()
		return True
	except OSError:
		return False


class Scenario:
	def __init__(self, name):
		self.name = name
		self.root = tempfile.mkdtemp(prefix=f"codebot-web-cleanup-{name}-")
		self.home = os.path.join(self.root, "home")
		self.tmp = os.path.join(self.root, "tmp")
		self.snap = os.path.join(self.home, "snap", "firefox", "common")
		self.state = os.path.join(self.root, "state")
		self.bin = os.path.join(self.root, "bin")
		self.neighbour = os.path.join(self.snap, "neighbour")
		self.sentinel = os.path.join(self.neighbour, "sentinel.txt")
		self.runner = None
		self.returncode = None
		self.output = ""
		for path in (self.home, self.tmp, self.snap, self.state, self.bin, self.neighbour): os.makedirs(path)
		with open(self.sentinel, "w", encoding="utf-8") as f: f.write(SENTINEL)
		with open(os.path.join(self.root, "config.json"), "w", encoding="utf-8") as f:
			json.dump({"state": self.state, "http": "complete" if name in ("child-outlives", "teardown-sigterm") else "hold",
				"file": "child-outlives" if name == "child-outlives" else "hold", "late_delay": 0.5,
				"shutdown": "delayed" if name == "teardown-sigterm" else "default", "shutdown_delay": 0.5}, f)
		for browser in ("fake-firefox", "fake-chrome"):
			path = os.path.join(self.bin, browser)
			with open(path, "w", encoding="utf-8") as f: f.write(STANDIN)
			os.chmod(path, 0o755)
		self.scripts = {os.fsencode(os.path.join(self.bin, browser)) for browser in ("fake-firefox", "fake-chrome")}

	def launches(self):
		records = []
		for name in sorted(os.listdir(self.state)):
			if name.startswith("launch-") and name.endswith(".json"):
				try:
					with open(os.path.join(self.state, name), encoding="utf-8") as f: records.append(json.load(f))
				except (OSError, ValueError): pass
		records.sort(key=lambda r: r.get("url", ""))
		return records

	def start_runner(self, browsers, filt=""):
		env = dict(os.environ)
		env.update(HOME=self.home, TMPDIR=self.tmp, TMP=self.tmp, TEMP=self.tmp, BROWSERS=browsers)
		env["PATH"] = self.bin + os.pathsep + env.get("PATH", "")
		env.pop("SHOT", None)
		cmd = [sys.executable, RUNNER] + ([filt] if filt else [])
		self.runner = subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
		return self.runner

	def finish_runner(self, timeout=EXIT_TIMEOUT):
		if self.runner is None: return False
		try:
			out, err = self.runner.communicate(timeout=timeout)
			self.returncode = self.runner.returncode; self.output = out + err
			return False
		except subprocess.TimeoutExpired:
			try: os.kill(self.runner.pid, signal.SIGKILL)
			except ProcessLookupError: pass
			try: out, err = self.runner.communicate(timeout=5); self.output = out + err
			except subprocess.TimeoutExpired: pass
			self.returncode = self.runner.returncode
			return True

	def check_sentinel(self, reasons):
		try: text = open(self.sentinel, encoding="utf-8").read()
		except OSError: text = None
		if text != SENTINEL: reasons.append("the neighbouring sentinel did not survive")

	def check_owned_dirs(self, records, reasons):
		for record in records:
			for key in ("temp_dir", "copy_dir"):
				path = record.get(key)
				if path and os.path.lexists(path): reasons.append(f"owned directory remains: {path}")
		leftovers = sorted(set(os.listdir(self.snap)) - {"neighbour"})
		if leftovers: reasons.append("entries remain beside the sentinel: " + ", ".join(leftovers))


def stop_processes(scenario, timeout=7):
	"""Stop only the concrete PIDs of this scenario's stand-in processes."""
	deadline = time.monotonic() + timeout
	for sig, grace in ((signal.SIGTERM, 2), (signal.SIGKILL, 5)):
		procs = scenario_processes(scenario)
		if not procs: return []
		for pid, _ in procs:
			try: os.kill(pid, sig)
			except OSError: pass
		wait_until(lambda: not scenario_processes(scenario), min(grace, max(0.1, deadline - time.monotonic())))
	return scenario_processes(scenario)


def teardown(scenario):
	errors = []
	if scenario.runner is not None and scenario.runner.poll() is None:
		try: os.kill(scenario.runner.pid, signal.SIGKILL)
		except OSError: pass
		try: scenario.runner.communicate(timeout=5)
		except subprocess.TimeoutExpired: errors.append("the runner did not exit after SIGKILL")
	left = stop_processes(scenario)
	if left: errors.append("scenario processes still alive: " + ", ".join(str(pid) for pid, _ in left))
	deadline = time.monotonic() + 5
	while os.path.lexists(scenario.root) and time.monotonic() < deadline:
		shutil.rmtree(scenario.root, ignore_errors=True)
		if os.path.lexists(scenario.root): time.sleep(0.1)
	if os.path.lexists(scenario.root): errors.append(f"could not remove the scenario root: {scenario.root}")
	left = scenario_processes(scenario)
	if left: errors.append("scenario processes appeared after removal: " + ", ".join(str(pid) for pid, _ in left))
	return errors


def scenario_signal(scenario, sig, reasons):
	runner = scenario.start_runner("fake-firefox fake-chrome")
	ready = None
	end = time.monotonic() + READY_TIMEOUT
	while time.monotonic() < end and ready is None:
		ready = next((r for r in scenario.launches() if r["browser"] == "fake-firefox" and r.get("kind") == "hold"), None)
		if ready is None:
			if runner.poll() is not None: break
			time.sleep(0.05)
	if ready is None:
		reasons.append(f"no readiness marker (runner status {runner.poll()})")
		return ""
	if runner.poll() is not None:
		reasons.append(f"the runner exited before the signal with status {runner.returncode}")
		return f"runner status {runner.returncode}"
	if ready["pgid"] == runner.pid or ready["sid"] == runner.pid:
		reasons.append("the stand-in browser shares the runner's process group or session")
	try: os.kill(runner.pid, sig) # signal only the runner
	except ProcessLookupError: pass
	timed_out = scenario.finish_runner()
	if timed_out: reasons.append(f"the runner did not exit within {EXIT_TIMEOUT}s of {signal.Signals(sig).name}")
	if scenario.returncode == 0: reasons.append("the runner exited with status 0 after the interruption")
	if not wait_until(lambda: not scenario_processes(scenario), 1.0):
		live = scenario_processes(scenario)
		reasons.append("surviving stand-in browser processes: " + ", ".join(f"{pid} ({cmd})" for pid, cmd in live))
	records = scenario.launches()
	first = [r for r in records if r["browser"] == "fake-firefox"]
	second = [r for r in records if r["browser"] == "fake-chrome"]
	if len(first) != 1: reasons.append(f"expected one launch of fake-firefox, got {len(first)}")
	if second: reasons.append(f"another browser launched after the interruption: {', '.join(r['browser'] for r in second)}")
	scenario.check_owned_dirs(records, reasons)
	scenario.check_sentinel(reasons)
	return f"runner status {scenario.returncode}"


def scenario_child_outlives(scenario, reasons):
	runner = scenario.start_runner("fake-firefox", "from the disk")
	file_launch = None
	end = time.monotonic() + READY_TIMEOUT + 10
	while time.monotonic() < end and file_launch is None:
		file_launch = next((r for r in scenario.launches() if r.get("url", "").startswith("file://")), None)
		if file_launch is None:
			if runner.poll() is not None: break
			time.sleep(0.05)
	if file_launch is None:
		reasons.append(f"no readiness marker for the file screenshot (runner status {runner.poll()})")
		return ""
	timed_out = scenario.finish_runner()
	if timed_out: reasons.append(f"the runner did not exit within {EXIT_TIMEOUT}s")
	if scenario.returncode == 0: reasons.append("the runner exited with status 0 although no screenshot was made")
	if scenario_processes(scenario):
		wait_until(lambda: not scenario_processes(scenario) or any(f.endswith(".ready") for f in os.listdir(scenario.state)), 3.0)
	if not wait_until(lambda: not scenario_processes(scenario), 1.0):
		live = scenario_processes(scenario)
		reasons.append("the browser child outlived the launcher and the runner: " + ", ".join(f"{pid} ({cmd})" for pid, cmd in live))
	records = scenario.launches()
	if sum(r.get("kind") == "http" for r in records) != 1: reasons.append("the HTTP test did not run exactly once")
	if sum(r.get("kind") == "file" for r in records) != 1: reasons.append("the file screenshot did not run exactly once")
	if any(r["browser"] != "fake-firefox" for r in records): reasons.append("an unexpected browser was launched")
	scenario.check_owned_dirs(records, reasons)
	scenario.check_sentinel(reasons)
	return f"runner status {scenario.returncode}"


def scenario_teardown_signal(scenario, reasons):
	runner = scenario.start_runner("fake-firefox fake-chrome")
	ready = None
	end = time.monotonic() + READY_TIMEOUT
	while time.monotonic() < end and ready is None:
		ready = next((r for r in scenario.launches() if r["browser"] == "fake-firefox" and r.get("kind") == "http"), None)
		if ready is None:
			if runner.poll() is not None: break
			time.sleep(0.05)
	if ready is None:
		reasons.append(f"no readiness marker for the HTTP test (runner status {runner.poll()})")
		return ""
	started = []
	end = time.monotonic() + READY_TIMEOUT
	while time.monotonic() < end and not started:
		started = [f for f in os.listdir(scenario.state) if f.startswith("shutdown-") and f.endswith(".started")]
		if not started and runner.poll() is not None: break
		time.sleep(0.05)
	if not started:
		reasons.append(f"the browser did not enter shutdown before the teardown signal (runner status {runner.poll()})")
		return f"runner status {runner.poll()}"
	if runner.poll() is not None:
		reasons.append(f"the runner exited with status {runner.returncode} before the teardown signal")
	else:
		try: os.kill(runner.pid, signal.SIGTERM) # signal only the runner, during its browser cleanup
		except ProcessLookupError: pass
	timed_out = scenario.finish_runner()
	if timed_out: reasons.append(f"the runner did not exit within {EXIT_TIMEOUT}s of the teardown signal")
	if scenario.returncode == 0: reasons.append("the runner exited with status 0 after an interruption during cleanup")
	live_now = scenario_processes(scenario)
	if live_now: reasons.append("a stand-in browser survived the runner after the interruption during cleanup: " + ", ".join(f"{pid} ({cmd})" for pid, cmd in live_now))
	wait_until(lambda: any(f.startswith("shutdown-") and f.endswith(".finished") for f in os.listdir(scenario.state)) or not scenario_processes(scenario), 3.0)
	if scenario_processes(scenario) and not live_now:
		live = scenario_processes(scenario)
		reasons.append("surviving stand-in browser processes after teardown interruption: " + ", ".join(f"{pid} ({cmd})" for pid, cmd in live))
	records = scenario.launches()
	first = [r for r in records if r["browser"] == "fake-firefox"]
	second = [r for r in records if r["browser"] == "fake-chrome"]
	if len(first) != 1: reasons.append(f"expected one launch of fake-firefox, got {len(first)}")
	if second: reasons.append(f"another browser launched after the teardown interruption: {', '.join(r['browser'] for r in second)}")
	scenario.check_owned_dirs(records, reasons)
	scenario.check_sentinel(reasons)
	return f"runner status {scenario.returncode}"


def main():
	if not proc_available():
		print("SKIP web cleanup: /proc/self/stat or /proc/self/cmdline is unavailable")
		print("SUMMARY web cleanup passed=0 failed=0 skipped=1")
		return 0
	results = []
	for name, sig in (("sigterm", signal.SIGTERM), ("sigint", signal.SIGINT)):
		scenario = Scenario(name)
		reasons, info = [], ""
		try: info = scenario_signal(scenario, sig, reasons)
		except Exception as error: reasons.append(f"unexpected exception: {error!r}")
		finally:
			for error in teardown(scenario): reasons.append("teardown: " + error)
		results.append((name, reasons, info))
	scenario = Scenario("child-outlives")
	reasons, info = [], ""
	try: info = scenario_child_outlives(scenario, reasons)
	except Exception as error: reasons.append(f"unexpected exception: {error!r}")
	finally:
		for error in teardown(scenario): reasons.append("teardown: " + error)
	results.append(("child-outlives", reasons, info))
	scenario = Scenario("teardown-sigterm")
	reasons, info = [], ""
	try: info = scenario_teardown_signal(scenario, reasons)
	except Exception as error: reasons.append(f"unexpected exception: {error!r}")
	finally:
		for error in teardown(scenario): reasons.append("teardown: " + error)
	results.append(("teardown-sigterm", reasons, info))
	passed = sum(not reasons for _, reasons, _ in results)
	for name, reasons, info in results:
		print(f"{'PASS' if not reasons else 'FAIL'} web cleanup {name}" + (f" ({info})" if info else ""))
		for reason in reasons: print("  - " + reason)
	print(f"SUMMARY web cleanup passed={passed} failed={len(results) - passed}")
	return 1 if passed != len(results) else 0

if __name__ == "__main__": sys.exit(main())
