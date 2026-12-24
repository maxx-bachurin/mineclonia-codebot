#!/usr/bin/env python3
"""Writes vectors.json: programs, and their codes made with Python's zlib, so that neither the mod nor the page checks only itself."""
import base64, json, os, zlib
here = os.path.dirname(os.path.abspath(__file__))
text = open(os.path.join(here, "../../web/definitions.js"), encoding="utf-8").read()
defs = json.loads(text.split("window.CODEBOT_DEFINITIONS = ", 1)[1].rstrip().rstrip(";"))
B = {b["type"]: b for b in defs["blocks"]}

def node(typ, fields=None, args=None, body=None, else_body=None):
	d = B[typ]; n = {"type": typ}
	if d["fields"]: n["fields"] = {f["name"]: f["default"] for f in d["fields"]}; n["fields"].update(fields or {})
	if d["args"]: n["args"] = {a["name"]: a["default"] for a in d["args"]}; n["args"].update(args or {})
	if d["body"]: n["body"] = body or []
	if d["else_body"]: n["else_body"] = else_body or []
	return n
def lit(typ, v): return node(typ, {"value": v})
def holder(r):
	"""A statement that takes this reporter."""
	out = B[r["type"]]["output"]
	if out == "bool": return node("if", None, {"cond": r})
	return node("say", None, {"text": r})

every = [node(b["type"]) if b["kind"] == "stmt" else holder(node(b["type"])) for b in defs["blocks"]]
values = []
for b in defs["blocks"]:
	for f in b["fields"]:
		for v in f.get("values") or []:
			n = node(b["type"], {f["name"]: v}); values.append(n if b["kind"] == "stmt" else holder(n))
deep = node("arith")
for i in range(12): deep = node("arith", {"op": "+-*/%"[i % 5]}, {"a" if i % 2 else "b": deep})
texts = ["", " ", "привет, мир", "a\"b\\c", "<b>&amp;</b><img src=x onerror=alert(1)>", "@1 %1 {dir}", "😀 日本語", "]button[0,0;1,1;a;b]", "null", "0", "%{BKY_X}", "я" * 128]
numbers = [0, -1, 0.5, 1e9, -1e9, 1.25e-7, 123456.789]
programs = {
	"empty": [],
	"every block": every,
	"every value": values,
	"nested": [node("repeat", None, {"n": node("count")}, [node("if_else", None, {"cond": node("logic", {"op": "or"}, {"a": node("not", None, {"a": node("last_ok")}), "b": node("compare", {"op": "~="}, {"a": node("inspect"), "b": lit("item", "mcl_core:dirt")})})},
		[node("dig"), node("move")], [node("while", None, {"cond": node("near")}, [node("attack")])])]), node("say", None, {"text": deep})],
	"texts": [node("say", None, {"text": lit("text", t)}) for t in texts],
	"numbers": [node("wait", None, {"sec": lit("num", v)}) for v in numbers],
	"names": [node("set_var", {"name": t}, {"value": node("get_var", {"name": t})}) for t in ["x", "счёт", "a b", "%1", "new…", "%{BKY_DELETE_BLOCK}", "---", "separator", "__proto__", "constructor", "<i>"]],
	"items": [node("if", None, {"cond": node("block_is", {"dir": "down"}, {"item": lit("item", v)})}) for v in ["", "mcl_core:stone", "some_mod:unknown", "group:wood", "toString"]],
	"any takes all": [node("set_var", None, {"value": v}) for v in [lit("bool", "false"), lit("item", "mcl_core:apple"), lit("text", "5"), lit("num", 5), node("detect"), node("inspect")]],
	"not taken: bool in a number through any": [node("move", None, {"n": node("get_var")}), node("if", None, {"cond": node("get_var")})],
	"long": [node("repeat", None, None, [node("move"), node("dig")]) for _ in range(80)],
}
def sparse(v):
	"""As Lua writes it: empty tables are null."""
	if isinstance(v, dict): return {k: sparse(x) for k, x in v.items()}
	if isinstance(v, list): return [sparse(x) for x in v] if v else None
	return v
out = []
for name, body in programs.items():
	p = {"version": 1, "body": body}; j = json.dumps(sparse(p), ensure_ascii=False, separators=(",", ":"))
	out.append({"name": name, "program": p, "json": j, "code": "codebot1." + base64.urlsafe_b64encode(zlib.compress(j.encode(), 9)).decode().rstrip("=")})
with open(os.path.join(here, "vectors.json"), "w", encoding="utf-8") as f: f.write("[\n" + ",\n".join(json.dumps(v, ensure_ascii=False) for v in out) + "\n]\n")
