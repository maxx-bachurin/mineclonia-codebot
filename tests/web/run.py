#!/usr/bin/env python3
"""Tests of the page in headless browsers. Usage: tests/web/run.py [filter]. BROWSERS names them (default: those of firefox and
google-chrome that are installed), SHOT=<file.png> keeps a picture, with the name of the browser added.

Firefox from a snap sees neither /tmp nor hidden directories, so the temporary files live in ~/snap if that exists."""
import base64, contextlib, functools, http.server, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time, urllib.parse, zlib
here = os.path.dirname(os.path.abspath(__file__)); root = os.path.dirname(os.path.dirname(here))
browsers = os.environ.get("BROWSERS", "").split() or [b for b in ("firefox", "google-chrome") if shutil.which(b)]
result, missing, codes, done, game, asked = {}, [], {}, threading.Event(), {}, []

class CleanupError(RuntimeError):
	pass

pending_interrupt = None
cleanup_depth = 0

def interrupted(signum, frame):
	global pending_interrupt
	if cleanup_depth:
		if pending_interrupt is None: pending_interrupt = signum
		return
	raise KeyboardInterrupt

signal.signal(signal.SIGTERM, interrupted)
signal.signal(signal.SIGINT, interrupted)

class Handler(http.server.SimpleHTTPRequestHandler):
	def translate_path(self, path):
		path = urllib.parse.unquote(path.split("?")[0].split("#")[0])
		base = root if path.startswith("/web/") else here
		full = os.path.realpath(os.path.join(base, path.lstrip("/")))
		return full if full.startswith(os.path.realpath(base) + os.sep) else os.path.join(here, "none")
	def do_GET(self):
		if self.path == "/asked": return self.reply(200, asked)
		if self.path.split("?")[0] != "/web/index.html": return super().do_GET()
		# The page, with a call of the test before its own scripts.
		page = open(root + "/web/index.html", encoding="utf-8").read(); assert "<head>" in page
		self.send(200, page.replace("<head>", "<head><script>if (parent !== window && parent.prepareFrame) parent.prepareFrame(window);</script>").encode(), "text/html; charset=utf-8")
	def reply(self, code, data):
		self.send(code, json.dumps(data).encode(), "application/json")
	def send(self, code, text, kind):
		self.send_response(code); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(text))); self.end_headers()
		try: self.wfile.write(text)
		except ConnectionError: pass # the page has gone on without waiting for the answer
	def do_POST(self):
		data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
		if self.path == "/web/api": # the game, as the test wants it: {what: answer}, with "wait" in seconds and "status"
			asked.append(dict(data, type=self.headers["Content-Type"])); a = dict(game.get("nokey" if data.get("do") == "hello" and not data.get("t") else data.get("do"), {"ok": False, "error": "key"})); time.sleep(a.pop("wait", 0)); return self.reply(a.pop("status", 200), a)
		self.send_response(204); self.end_headers()
		if self.path == "/game": game.clear(); asked.clear(); game.update(data)
		elif self.path == "/code": codes[data["name"]] = data["code"]
		else: result.update(data); done.set()
	def send_error(self, code, *a):
		if not self.path.endswith("favicon.ico"): missing.append(f"{code} {self.path}")
		super().send_error(code, *a)
	def log_message(self, *a): pass

def temp_parent():
	snap = os.path.expanduser("~/snap/firefox/common")
	return snap if os.path.isdir(snap) else None

def remove_tree(path):
	last = None
	for attempt in range(20):
		if not os.path.lexists(path): return
		try:
			shutil.rmtree(path)
		except OSError as error:
			last = error
		else:
			return
		if not os.path.lexists(path): return
		time.sleep(0.05 if attempt < 10 else 0.1)
	if not os.path.lexists(path): return
	raise CleanupError(f"cannot remove {path}: {last}")

@contextlib.contextmanager
def defer_interrupts():
	global cleanup_depth
	cleanup_depth += 1
	try: yield
	finally: cleanup_depth -= 1

def check_interrupt():
	global pending_interrupt
	if pending_interrupt is not None and cleanup_depth == 0:
		pending_interrupt = None
		raise KeyboardInterrupt

@contextlib.contextmanager
def owned_dir(parent=None):
	path = tempfile.mkdtemp(dir=parent); failure = None
	try:
		yield path
	except BaseException as error:
		failure = error; raise
	finally:
		try:
			with defer_interrupts(): remove_tree(path)
		except CleanupError as error:
			if failure is not None: raise error from failure
			raise

def group_live(pgid):
	"""Live, non-zombie processes of a group. A group with only zombies has stopped."""
	if not os.path.isdir("/proc"):
		try: os.killpg(pgid, 0)
		except ProcessLookupError: return []
		except PermissionError: return [pgid]
		return [pgid]
	members = []
	for entry in os.listdir("/proc"):
		if not entry.isdigit(): continue
		try:
			stat = open(f"/proc/{entry}/stat", "rb").read(); rest = stat.rsplit(b")", 1)[1].split()
			if rest[0] != b"Z" and int(rest[2]) == pgid: members.append(int(entry))
		except (OSError, IndexError, ValueError): continue
	return members

def stop_group(p):
	pgid = p.pid; p.poll() # reap the launcher if it already exited
	for sig, seconds in ((signal.SIGTERM, 20), (signal.SIGKILL, 5)):
		members = group_live(pgid)
		if not members: break
		try: os.killpg(pgid, sig)
		except ProcessLookupError: pass
		deadline = time.monotonic() + seconds
		while members and time.monotonic() < deadline:
			remaining = max(0.01, deadline - time.monotonic())
			if p.poll() is None:
				try: p.wait(timeout=min(0.1, remaining))
				except subprocess.TimeoutExpired: pass
			else: time.sleep(0.05)
			members = group_live(pgid)
	members = group_live(pgid)
	if members: raise CleanupError(f"browser process group {pgid} is still running: {', '.join(map(str, members))}")
	try: p.wait(timeout=1)
	except subprocess.TimeoutExpired: raise CleanupError(f"browser launcher {p.pid} was not reaped")

@contextlib.contextmanager
def launched(cmd):
	p = None; failure = None
	try:
		p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
		yield p
	except BaseException as error:
		failure = error; raise
	finally:
		if p is not None:
			try:
				with defer_interrupts(): stop_group(p)
			except CleanupError as error:
				if failure is not None: raise error from failure
				raise

def run(browser, url, timeout, until=None):
	firefox = "firefox" in browser; base = temp_parent()
	with owned_dir(base) as t:
		os.mkdir(t + "/profile"); shot = t + "/shot.png"; picture = [] if until else ["--window-size=1280,800"]
		if firefox:
			open(t + "/profile/user.js", "w").write('user_pref("datareporting.policy.dataSubmissionEnabled", false);\nuser_pref("toolkit.telemetry.enabled", false);\nuser_pref("browser.shell.checkDefaultBrowser", false);\n')
			args = ["--headless", "--no-remote", "--profile", t + "/profile", *picture, *([] if until else ["--screenshot", shot])]
		else:
			args = ["--headless=new", "--user-data-dir=" + t + "/profile", "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--disable-sync", "--disable-component-update",
				*picture, *([] if until else ["--screenshot=" + shot, "--hide-scrollbars", "--virtual-time-budget=5000"])]
		with launched([browser, *args, url]) as p:
			try:
				if until: until.wait(timeout)
				else: p.wait(timeout)
			except subprocess.TimeoutExpired: pass
		result = open(shot, "rb").read() if os.path.exists(shot) else None
	check_interrupt()
	return result

def pixels(png):
	"""Yields the pixels of an 8 bit RGB or RGBA picture."""
	pos, data = 8, b""
	while pos < len(png):
		n = int.from_bytes(png[pos:pos + 4], "big"); kind, body = png[pos + 4:pos + 8], png[pos + 8:pos + 8 + n]; pos += 12 + n
		if kind == b"IHDR": wide, high, bpp = int.from_bytes(body[:4], "big"), int.from_bytes(body[4:8], "big"), {2: 3, 6: 4}[body[9]]
		if kind == b"IDAT": data += body
	data, old, step = zlib.decompress(data), bytearray(wide * bpp), wide * bpp + 1
	for y in range(high):
		f, line = data[y * step], bytearray(data[y * step + 1:(y + 1) * step])
		for i in range(len(line)):
			a = line[i - bpp] if i >= bpp else 0; b = old[i]; c = old[i - bpp] if i >= bpp else 0
			if f == 4: pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c); add = a if pa <= pb and pa <= pc else b if pb <= pc else c
			else: add = (0, a, b, (a + b) // 2)[f]
			line[i] = (line[i] + add) & 255
		for x in range(0, len(line), bpp): yield bytes(line[x:x + 3])
		old = line

if not browsers: sys.exit("FAIL web page: no browser, set BROWSERS")
for b in browsers:
	if not shutil.which(b): sys.exit(f"FAIL web page: {b} is not installed")
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler); threading.Thread(target=server.serve_forever, daemon=True).start()
word = sys.argv[1] if len(sys.argv) > 1 else ""; page_name = os.environ.get("TEST_PAGE", "test.html"); vectors = json.load(open(here + "/vectors.json", encoding="utf-8")); bad = False

def same(a, b): # 1 and 1.0 are the same number, True is not a number
	if isinstance(a, dict): return isinstance(b, dict) and a.keys() == b.keys() and all(same(a[k], b[k]) for k in a)
	if isinstance(a, list): return isinstance(b, list) and len(a) == len(b) and all(map(same, a, b))
	return a == b and isinstance(a, bool) == isinstance(b, bool)

for browser in browsers:
	for x in (result, missing, codes, done): x.clear()
	run(browser, f"http://127.0.0.1:{server.server_port}/{page_name}?filter={urllib.parse.quote(word)}", 1200, done)
	failures = list(result.get("failures", ["web page: no result, the browser did not answer"])); passed = result.get("passed", 0)
	expected_missing = os.environ.get("EXPECT_MISSING_PATH", "")
	if expected_missing:
		want = "404 " + expected_missing
		allowed = [m for m in missing if m == want]
		if len(allowed) != 1: failures.append(f"web page: expected exactly one {want}, got {len(allowed)}: {missing}")
		missing = [m for m in missing if m != want]
	failures += [f"web page: request failed: {m}" for m in missing]
	for v in vectors: # codes of the page, read by something else than the page
		if v["name"] in codes:
			c = codes[v["name"]].removeprefix("codebot1."); got = json.loads(zlib.decompress(base64.urlsafe_b64decode(c + "=" * (-len(c) % 4))))
			if not same(got, v["program"]): failures.append(f"web page: code of {v['name']} means something else")
		elif not word: failures.append(f"web page: no code for {v['name']}")
	if word in "from the disk":
		# Opened from the disk, without any server: the blocks have to be visible.
		code = next(v["code"] for v in vectors if v["name"] == "nested")
		with owned_dir(temp_parent()) as at:
			shutil.copytree(root + "/web", at + "/web"); png = run(browser, f"file://{at}/web/index.html#l=ru&n=Test&p={code}", 90)
		check_interrupt()
		if png:
			if os.environ.get("SHOT"): name, ext = os.path.splitext(os.environ["SHOT"]); open(f"{name}-{os.path.basename(browser)}{ext}", "wb").write(png)
			seen = {}
			for p in pixels(png): seen[p] = seen.get(p, 0) + 1
			few = [c for c in ("E0A100", "C8693B", "4CA64C") if seen.get(bytes.fromhex(c), 0) < 500]
			if few: failures.append("web page: from the disk: hardly any pixels of " + ", ".join(few))
			else: passed += 1
		else: failures.append("web page: from the disk: no picture")
	for f in failures: print(f"FAIL {browser}: {f}")
	print(f"SUMMARY web {browser} passed={passed} failed={len(failures)}", flush=True); bad = bad or bool(failures)
sys.exit(1 if bad else 0)
