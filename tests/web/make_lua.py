#!/usr/bin/env python3
"""Writes lua.json: programs and their text in Lua as spec 7.11 describes it, made here in Python, so that the page does not check only itself.
The test "lua: the texts are Lua" of the game lets the compiler of Lua read every one of them."""
import json, os, re
from decimal import Decimal
here = os.path.dirname(os.path.abspath(__file__))
text = open(os.path.join(here, "../../web/definitions.js"), encoding="utf-8").read()
defs = json.loads(text.split("window.CODEBOT_DEFINITIONS = ", 1)[1].rstrip().rstrip(";")); B = {b["type"]: b for b in defs["blocks"]}
KEYWORDS = set("and break do else elseif end false for function goto if in local nil not or repeat return then true until while".split()) | {"bot", "var", "math", "_"}
OPERATORS = {"arith", "compare", "logic", "not"}

def number(v):
	"""As JavaScript writes a number: 10, 0.5, 1.25e-7."""
	if v == int(v) and abs(v) < 1e21: return str(int(v))
	d = Decimal(repr(float(v))).normalize(); sign, tup, e = d.as_tuple(); s = "".join(map(str, tup)); k = len(s); n = k + e # value = 0.s * 10^n
	if k <= n <= 21: out = s + "0" * (n - k)
	elif 0 < n <= 21: out = s[:n] + "." + s[n:]
	elif -6 < n <= 0: out = "0." + "0" * -n + s
	else: out = s[0] + ("." + s[1:] if k > 1 else "") + "e" + ("+" if n - 1 > 0 else "-") + str(abs(n - 1))
	return ("-" if sign else "") + out

def string(s):
	out = []
	for c in s:
		if c == "\\": out.append("\\\\")
		elif c == '"': out.append('\\"')
		elif c == "\n": out.append("\\n")
		elif ord(c) < 32 or ord(c) == 127: out.append("\\%03d" % ord(c))
		else: out.append(c)
	return '"' + "".join(out) + '"'

def name(n): return n if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", n) and n not in KEYWORDS else "var[" + string(n) + "]"

def call(n):
	d = B[n["type"]]; parts = []
	for f in d["fields"]: v = n["fields"][f["name"]]; parts.append(number(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else string(v))
	for a in d["args"]: parts.append(expr(n["args"][a["name"]]))
	return f"bot.{n['type']}({', '.join(parts)})"

def inner(n): # an operator inside of an operator gets brackets, always: nobody has to know which one binds tighter
	return "(" + expr(n) + ")" if n["type"] in OPERATORS else expr(n)

def expr(n):
	t = n["type"]; f = n.get("fields", {}); a = n.get("args", {})
	if t == "num": return number(f["value"])
	if t in ("text", "item"): return string(f["value"])
	if t == "bool": return f["value"]
	if t == "get_var": return name(f["name"])
	if t == "arith": return f"{inner(a['a'])} {f['op']} {inner(a['b'])}"
	if t == "compare": return f"{inner(a['a'])} {'==' if f['op'] == '=' else f['op']} {inner(a['b'])}"
	if t == "logic": return f"{inner(a['a'])} {f['op']} {inner(a['b'])}"
	if t == "not": return "not " + inner(a["a"])
	if t == "random": return f"math.random({expr(a['a'])}, {expr(a['b'])})"
	return call(n)

def lines(body, depth=0):
	pad = "  " * depth; out = []
	for n in body:
		t = n["type"]; a = n.get("args", {}); f = n.get("fields", {})
		if t == "repeat": out += [f"{pad}for _ = 1, {expr(a['n'])} do", *lines(n["body"], depth + 1), pad + "end"]
		elif t == "forever": out += [pad + "while true do", *lines(n["body"], depth + 1), pad + "end"]
		elif t == "while": out += [f"{pad}while {expr(a['cond'])} do", *lines(n["body"], depth + 1), pad + "end"]
		elif t == "if": out += [f"{pad}if {expr(a['cond'])} then", *lines(n["body"], depth + 1), pad + "end"]
		elif t == "if_else": out += [f"{pad}if {expr(a['cond'])} then", *lines(n["body"], depth + 1), pad + "else", *lines(n["else_body"], depth + 1), pad + "end"]
		elif t == "set_var": out.append(f"{pad}{name(f['name'])} = {expr(a['value'])}")
		elif t == "change_var": out.append(f"{pad}{name(f['name'])} = {name(f['name'])} + {inner(a['by'])}")
		else: out.append(pad + call(n))
	return out

def node(typ, fields=None, args=None, body=None, else_body=None):
	d = B[typ]; n = {"type": typ}
	if d["fields"]: n["fields"] = {f["name"]: f["default"] for f in d["fields"]}; n["fields"].update(fields or {})
	if d["args"]: n["args"] = {a["name"]: a["default"] for a in d["args"]}; n["args"].update(args or {})
	if d["body"]: n["body"] = body or []
	if d["else_body"]: n["else_body"] = else_body or []
	return n
def num(v): return node("num", {"value": v})
def get(n): return node("get_var", {"name": n})
def op(typ, o, a, b): return node(typ, {"op": o}, {"a": a, "b": b})
def no(a): return node("not", None, {"a": a})
def let(n, v): return node("set_var", {"name": n}, {"value": v})

more = [
	("lua: operators", [let("x", op("arith", "*", op("arith", "+", num(1), num(2)), num(3))), let("x", op("arith", "-", num(1), op("arith", "-", num(2), num(3)))), let("x", op("arith", "-", get("x"), num(-1))), let("x", op("arith", "%", num(-7), num(3))),
		let("x", op("arith", "/", node("random", None, {"a": num(1), "b": op("arith", "+", num(2), num(3))}), node("count"))), let("b", op("logic", "and", op("compare", "<", num(1), num(2)), op("compare", ">=", get("x"), num(-0.5)))),
		let("b", no(no(node("last_ok")))), let("b", no(op("logic", "or", get("b"), node("detect")))), let("b", op("compare", "=", op("compare", "=", num(1), num(1)), node("bool", {"value": "true"}))), let("b", op("compare", "~=", node("text", {"value": "a"}), node("inspect"))),
		node("change_var", {"name": "x"}, {"by": num(-1)}), node("change_var", {"name": "x"}, {"by": op("arith", "*", num(2), num(3))}), node("wait", None, {"sec": op("arith", "+", num(0.1), num(0.2))})]),
	("lua: names", [let(n, get(n)) for n in ["x", "x1", "_x", "X_y_9", "_", "1x", "end", "nil", "not", "bot", "var", "math", "goto", "a b", "счёт", 'a"b', "a\\b", "", " "] if n != ""] + [node("change_var", {"name": "end"}, {"by": num(1)}), node("change_var", {"name": "steps"}, {"by": num(1)})]),
	("lua: control", [node("forever", None, None, [node("if_else", None, {"cond": node("near")}, [node("stop")], []), node("repeat", None, {"n": num(2)}, [node("repeat", None, {"n": get("n")}, [])]), node("while", None, {"cond": no(node("detect", {"dir": "down"}))}, [node("if", None, {"cond": node("bool", {"value": "false"})}, [node("come")])])])]),
	("lua: texts", [node("say", None, {"text": node("text", {"value": v})}) for v in ["", 'He said "hi"', "back\\slash", "привет 😀", "--[[ not a comment ]]", "]]"]] + [node("say", None, {"text": num(1e-7)}), node("say", None, {"text": num(0.00001)}), node("say", None, {"text": num(123456789.125)}), node("say", None, {"text": num(-0.75)})]),
]
vectors = json.load(open(os.path.join(here, "vectors.json"), encoding="utf-8"))
out = [{"name": v["name"], "program": v["program"], "text": "\n".join(lines(v["program"]["body"]))} for v in vectors] + [{"name": n, "program": {"version": 1, "body": b}, "text": "\n".join(lines(b))} for n, b in more]
json.dump(out, open(os.path.join(here, "lua.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=0)
for o in out[-4:]: print("--", o["name"]); print(o["text"])
