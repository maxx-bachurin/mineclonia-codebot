#!/usr/bin/env python3
"""The whole way: a real browser opens the page that the mod serves from inside a running game, sends a program and stops it (spec 7.6).
Then this script is an AI that helps over MCP, and the page is the child (7.9, 7.10).
Also clients that misbehave on the level of sockets. Usage: tests/web/direct.py. BROWSERS and SHOT as in run.py, PORT as in tests/run.sh."""
import glob, json, os, shutil, socket, struct, subprocess, sys, tempfile, time, urllib.error, urllib.request
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
browsers = os.environ.get("BROWSERS", "").split() or [b for b in ("firefox", "google-chrome") if shutil.which(b)]
port = int(os.environ.get("PORT", "31999")) + 2000; env = dict(os.environ, PORT=str(port - 2000)); bad = False

class Chrome:
	def __init__(self, name, home):
		r, self.out = os.pipe(); self.inp, w = os.pipe(); self.n, self.rest = 0, b""
		def wire(): a, b = os.dup(r), os.dup(w); os.dup2(a, 3); os.dup2(b, 4)
		self.p = subprocess.Popen([name, "--headless=new", "--remote-debugging-pipe", "--user-data-dir=" + home, "--no-first-run", "--disable-background-networking", "--disable-sync", "--disable-component-update", "--window-size=1280,800"],
			preexec_fn=wire, close_fds=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True); os.close(r); os.close(w); self.session = None
		t = self.call("Target.createTarget", url="about:blank")["targetId"]; self.session = self.call("Target.attachToTarget", targetId=t, flatten=True)["sessionId"]
	def call(self, method, **params):
		self.n += 1; m = {"id": self.n, "method": method, "params": params}
		if self.session: m["sessionId"] = self.session
		os.write(self.out, json.dumps(m).encode() + b"\0")
		while True:
			while b"\0" not in self.rest:
				d = os.read(self.inp, 65536)
				if not d: raise RuntimeError("the browser went away")
				self.rest += d
			one, self.rest = self.rest.split(b"\0", 1); a = json.loads(one)
			if a.get("id") == self.n:
				if "error" in a: raise RuntimeError(a["error"])
				return a["result"]
	def open(self, url): self.call("Page.navigate", url=url)
	def run(self, js):
		r = self.call("Runtime.evaluate", expression="(() => {" + js + "})()", returnByValue=True)
		if "exceptionDetails" in r: raise RuntimeError(json.dumps(r["exceptionDetails"])[:300])
		return r["result"].get("value")
	def shot(self): return self.call("Page.captureScreenshot")["data"]

class Firefox:
	def __init__(self, name, home):
		with socket.socket() as s: s.bind(("127.0.0.1", 0)); at = s.getsockname()[1]
		open(home + "/user.js", "w").write(f'user_pref("marionette.port", {at});\nuser_pref("datareporting.policy.dataSubmissionEnabled", false);\nuser_pref("toolkit.telemetry.enabled", false);\nuser_pref("browser.shell.checkDefaultBrowser", false);\n')
		self.p = subprocess.Popen([name, "--headless", "--no-remote", "--marionette", "--profile", home, "--width", "1280", "--height", "800"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True); self.n = 0
		for _ in range(120):
			try: self.s = socket.create_connection(("127.0.0.1", at), 60); break
			except OSError: time.sleep(0.5)
		self.f = self.s.makefile("rb"); self.read(); self.call("WebDriver:NewSession"); self.call("WebDriver:SetWindowRect", width=1280, height=880)
	def read(self):
		n = b""
		while not n.endswith(b":"): n += self.f.read(1) or sys.exit("FAIL direct: firefox went away")
		return json.loads(self.f.read(int(n[:-1])))
	def call(self, method, **params):
		self.n += 1; m = json.dumps([0, self.n, method, params]).encode(); self.s.sendall(str(len(m)).encode() + b":" + m); a = self.read()
		if a[2]: raise RuntimeError(a[2])
		return a[3].get("value") if isinstance(a[3], dict) else a[3]
	def open(self, url): self.call("WebDriver:Navigate", url=url)
	def run(self, js): return self.call("WebDriver:ExecuteScript", script=js, args=[])
	def shot(self): return self.call("WebDriver:TakeScreenshot", full=False)

def until(what, fn, seconds=60):
	end = time.time() + seconds
	while time.time() < end:
		v = fn()
		if v: return v
		time.sleep(0.2)
	raise RuntimeError("never happened: " + what)

def hostile():
	"""Clients that a browser would not be. The game has to go on."""
	def c(): return socket.create_connection(("127.0.0.1", port), 15)
	get = f"GET /blockly/blockly.min.js HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n".encode()
	for _ in range(20): # ask for much and go away without reading, with a reset
		s = c(); s.sendall(get); time.sleep(0.02); s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()
	slow = [c() for _ in range(40)] # more than may be open, and they say nothing
	for s in slow: s.settimeout(20)
	t = time.time(); ended = 0
	for s in slow:
		try: ended += s.recv(10) == b""
		except ConnectionError: ended += 1
		except TimeoutError: pass
		s.close()
	if ended < 40 or time.time() - t > 19: raise RuntimeError(f"silent clients: {ended} of 40 were closed")
	s = c()
	for b in get: s.send(bytes([b])) # byte by byte
	d = b""
	while True:
		x = s.recv(65536)
		if not x: break
		d += x
	if not d.startswith(b"HTTP/1.1 200") or len(d) < 700000: raise RuntimeError("slow request: " + repr(d[:60]))
	def ask(data): # some programs close their sending side right after the request: the whole one gets its answer, a broken one ends soon
		s = c(); s.settimeout(5); s.sendall(data); s.shutdown(socket.SHUT_WR); d = b""
		while x := s.recv(65536): d += x
		return d
	d = ask(get)
	if not d.startswith(b"HTTP/1.1 200") or len(d) < 700000: raise RuntimeError("half-closed: " + repr(d[:60]))
	if ask(get[:30]) != b"": raise RuntimeError("half a request got an answer")
	if any(socket.socket().connect_ex((a, port)) == 0 for a in {x[4][0] for x in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET)} if not a.startswith("127.")): raise RuntimeError("reachable from other computers")

def strangers(world):
	"""Whoever is not near gets nothing and takes no place, even without a word."""
	own = [l for l in subprocess.run(["ip", "-4", "route", "get", "192.0.2.1"], stdout=subprocess.PIPE, text=True).stdout.split()]; own = own[own.index("src") + 1] if "src" in own else None
	try:
		if not own or own.startswith("127."): return
		many = [socket.create_connection((own, port), 5) for _ in range(30)]; t = time.time()
		for s in many:
			s.settimeout(5)
			try: d = s.recv(10)
			except ConnectionError: d = b""
			if d: raise RuntimeError("a stranger got an answer")
		if time.time() - t > 3: raise RuntimeError("silent strangers stay connected")
		s = socket.create_connection((own, port), 5); s.sendall(f"GET / HTTP/1.1\r\nHost: {own}:{port}\r\n\r\n".encode())
		try: d = s.recv(10)
		except ConnectionError: d = b""
		if d: raise RuntimeError("a stranger got the page")
	finally: open(world + "/stranger_done.txt", "w").close()

def helper(b, key):
	"""An AI over MCP gives a hint, a task and an example; the page shows them and answers."""
	n = [0]
	def mcp(method, **params):
		n[0] += 1; q = urllib.request.Request(f"http://127.0.0.1:{port}/mcp", json.dumps({"jsonrpc": "2.0", "id": n[0], "method": method, "params": params}).encode(), {"Content-Type": "application/json", "Authorization": "Bearer " + key})
		try: a = json.load(urllib.request.urlopen(q, timeout=15))
		except urllib.error.HTTPError as e: raise RuntimeError(f"{method}: HTTP {e.code} {e.read()[:200]!r}")
		if "result" not in a: raise RuntimeError(f"{method}: {a}")
		return a["result"]
	def tool(name, **args):
		r = mcp("tools/call", name=name, arguments=args); t = r["content"][0]["text"]
		if r["isError"]: raise RuntimeError(f"{name}: {t}")
		return t
	def look(): time.sleep(0.3); return json.loads(tool("look"))
	if mcp("initialize", protocolVersion="2025-06-18", capabilities={}, clientInfo={"name": "test", "version": "1"})["protocolVersion"] != "2025-06-18": raise RuntimeError("the version")
	if sorted(t["name"] for t in mcp("tools/list")["tools"]) != ["blocks", "example", "hint", "look", "task"]: raise RuntimeError("the tools")
	first = look()
	if [x["type"] for x in first["program"]] != ["wait", "say"] or first["bot"] != "Bot": raise RuntimeError(f"look: {first}")
	tool("hint", text="Try a loop!\nIt repeats."); tool("task", title="Tunnel", text="Dig three blocks."); tool("example", title="A loop", note="Count the turns.", program=[{"type": "repeat", "n": 3, "body": [{"type": "dig"}, {"type": "move"}]}])
	shows = lambda s, t: b.run(f"const e = document.querySelector({json.dumps(s)}); return !!e && e.getClientRects().length > 0 && e.textContent === {json.dumps(t)}")
	until("the hint on the page", lambda: shows("#helper-hint", "Try a loop!\nIt repeats."), 40)
	if not (shows("#helper-task-title", "Tunnel") and shows("#helper-example-title", "A loop") and shows("#helper-example-note", "Count the turns.")): raise RuntimeError("task and example are not on the page")
	if os.environ.get("SHOT"): import base64; stem, ext = os.path.splitext(os.environ["SHOT"]); open(f"{stem}-helper-{os.path.basename(b.p.args[0])}{ext}", "wb").write(base64.b64decode(b.shot()))
	b.run("document.querySelector('#helper-done').click()"); until("the helper learns that the task is done", lambda: look()["task"]["done"], 30)
	b.run("document.querySelector('#helper-look').click()"); until("the example among the blocks", lambda: b.run("return window.codebot.program().body.map(n => n.type).join(' ') === 'repeat'"), 30)
	seen = until("the helper sees what the child looks at", lambda: (lambda d: d["example"]["state"] == "opened" and d.get("draft") and d)(look()), 30)
	if [x["type"] for x in seen["draft"]] != ["repeat"] or [x["type"] for x in seen["program"]] != ["wait", "say"]: raise RuntimeError(f"the draft or the program of the bot: {seen}")

if not browsers: sys.exit("FAIL direct: no browser, set BROWSERS")
for name, share in [(b, s) for b in browsers for s in ("off", "network")]: # with "network" like a tablet: by the address in the network, with a code
	snap = os.path.expanduser("~/snap/firefox/common"); t = tempfile.mkdtemp(dir=snap if os.path.isdir(snap) else None); os.mkdir(t + "/p"); b = None; why = None
	game = subprocess.Popen([root + "/tests/run.sh", "browser:"], env=dict(env, DIRECT=t, SHARE=share, TIMEOUT="200"), stdout=subprocess.PIPE, text=True)
	try:
		def found(n): return next(iter(glob.glob(t + "/codebot.*/worlds/w/" + n)), None)
		if share == "network":
			f = until("the game starts", lambda: found("stranger.txt") or found("direct.txt") or game.poll() is not None and sys.exit("FAIL direct: the game ended early\n" + game.stdout.read()), 120)
			if "stranger" in f and open(f).read() == "go": strangers(os.path.dirname(f))
		url = until("the game starts", lambda: (glob.glob(t + "/codebot.*/worlds/w/direct.txt") and open(glob.glob(t + "/codebot.*/worlds/w/direct.txt")[0]).read()) or game.poll() is not None and sys.exit("FAIL direct: the game ended early\n" + game.stdout.read()), 120)
		if url == "none": why = "no network here, the way of a tablet was not tested"; raise RuntimeError(why)
		url, _, code = url.partition(" ")
		if share == "off": hostile()
		else: # one device takes all that it can get, and the computer itself still gets the page
			at = url.split("/")[2].split(":")[0]; many = [socket.create_connection((at, port), 5) for _ in range(30)]; time.sleep(0.5)
			with socket.create_connection(("127.0.0.1", port), 5) as s:
				s.sendall(f"GET / HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n".encode())
				try: d = s.recv(12)
				except ConnectionError: d = b""
			for m in many: m.close()
			if d != b"HTTP/1.1 200": raise RuntimeError("one device locks out the others")
		b = (Firefox if "firefox" in name else Chrome)(name, t + "/p"); scan = code and "firefox" not in name; b.open(url + f"#c={code}&l=en" if scan else url) # Chrome comes by the QR code, Firefox types
		if code and not scan:
			until("the box for the code", lambda: b.run("const p = document.querySelector('#pair'); return !!p && !p.hidden"))
			b.run(f"const f = document.querySelector('#pair-code'); f.value = '{code}'; f.dispatchEvent(new InputEvent('input', {{bubbles: true}}))")
		until("the program of the agent", lambda: b.run("return !!window.codebot && !!window.codebot.workspace && window.codebot.program().body.map(n => n.type).join(' ') === 'dig move'"))
		b.run("""window.broken = []; document.addEventListener("securitypolicyviolation", e => broken.push(e.violatedDirective + " " + e.blockedURI)); window.addEventListener("error", e => broken.push(e.message));
			const n = (t, v) => ({type: t, fields: {value: v}}); codebot.load({version: 1, body: [{type: "wait", args: {sec: n("num", 60)}}, {type: "say", args: {text: n("text", "Привет")}}]}); document.querySelector("#run").click();""")
		until("the state on the page", lambda: "unning" in b.run("return document.querySelector('#state').textContent")); msg = b.run("return document.querySelector('#message').textContent")
		if "2" not in msg: raise RuntimeError("message: " + msg)
		if os.environ.get("SHOT"): import base64; stem, ext = os.path.splitext(os.environ["SHOT"]); open(f"{stem}-{os.path.basename(name)}{ext}", "wb").write(base64.b64decode(b.shot()))
		until("ready", lambda: b.run("return !document.querySelector('#stop').disabled")); b.run("document.querySelector('#stop').click()"); until("stopped", lambda: "dle" in b.run("return document.querySelector('#state').textContent"))
		helper(b, open(until("the key of the helper", lambda: found("helper.txt"))).read()); open(os.path.dirname(found("helper.txt")) + "/helper_done.txt", "w").close()
		if isinstance(b, Chrome): # a tablet held sideways: everything is big enough for a finger
			b.call("Emulation.setDeviceMetricsOverride", width=1180, height=820, deviceScaleFactor=1, mobile=True); b.call("Emulation.setTouchEmulationEnabled", enabled=True); time.sleep(1)
			small = b.run("""if (!matchMedia("(pointer: coarse)").matches) return "not a touch screen"; return [...document.querySelectorAll("button, select, .blocklyToolboxCategory, .blocklyZoom")].filter(e => e.getClientRects().length).map(e => [e.id || e.textContent || "zoom", e.getBoundingClientRect()])
				.filter(([n, r]) => n === "zoom" || r.width < 43.5 || r.height < 43.5 || r.right > innerWidth + 0.5).map(([n, r]) => `${n} ${Math.round(r.width)}x${Math.round(r.height)}`).join(", ")""")
			if small: raise RuntimeError("too small for a finger: " + small)
		if b.run("return broken.join('; ')"): raise RuntimeError("the page complains: " + b.run("return broken.join('; ')"))
	except (RuntimeError, OSError, TimeoutError) as e: why = str(e); bad = True
	finally:
		if b:
			try: os.killpg(b.p.pid, 15); b.p.wait(20)
			except (ProcessLookupError, subprocess.TimeoutExpired): pass
		if why and game.poll() is None: subprocess.run(["pkill", "-TERM", "-P", str(game.pid)])
		out = game.communicate(timeout=250)[0]; shutil.rmtree(t, ignore_errors=True)
	if why: print(f"FAIL {name}, sharing {share}: {why}")
	elif game.returncode: bad = True
	print("\n".join(f"{name}, sharing {share}: {l}" for l in out.strip().splitlines()), flush=True)
sys.exit(1 if bad else 0)
