"use strict";
/* SPDX-License-Identifier: GPL-3.0-or-later */
(function () {
  const D = window.CODEBOT_DEFINITIONS || { blocks: [] };
  const DEFS = new Map();
  for (const def of D.blocks || []) DEFS.set(def.type, def);
  const KEYWORDS = new Set(("and break do else elseif end false for function goto if in local nil not or repeat return then true until while").split(" "));
  KEYWORDS.add("bot");
  KEYWORDS.add("var");
  KEYWORDS.add("math");
  KEYWORDS.add("_");
  const OPERATORS = new Set(["arith", "compare", "logic", "not"]);

  function number(v) {
    return String(v);
  }

  function string(s) {
    let out = "";
    for (const ch of String(s)) {
      const c = ch.codePointAt(0);
      if (ch === "\\") out += "\\\\";
      else if (ch === '"') out += '\\"';
      else if (ch === "\n") out += "\\n";
      else if (c < 32 || c === 127) out += "\\" + String(c).padStart(3, "0");
      else out += ch;
    }
    return '"' + out + '"';
  }

  function name(n) {
    const s = String(n);
    return /^[A-Za-z_][A-Za-z0-9_]*$/.test(s) && !KEYWORDS.has(s) ? s : "var[" + string(s) + "]";
  }

  function call(n) {
    const d = DEFS.get(n.type);
    const fields = n.fields || {};
    const args = n.args || {};
    const parts = [];
    if (d) {
      for (const f of d.fields) {
        const v = fields[f.name];
        parts.push(typeof v === "number" ? number(v) : string(v));
      }
      for (const a of d.args) parts.push(expr(args[a.name]));
    }
    return "bot." + n.type + "(" + parts.join(", ") + ")";
  }

  function inner(n) {
    return n && OPERATORS.has(n.type) ? "(" + expr(n) + ")" : expr(n);
  }

  function expr(n) {
    const t = n.type;
    const f = n.fields || {};
    const a = n.args || {};
    if (t === "num") return number(f.value);
    if (t === "text" || t === "item") return string(f.value);
    if (t === "bool") return f.value;
    if (t === "get_var") return name(f.name);
    if (t === "arith") return inner(a.a) + " " + f.op + " " + inner(a.b);
    if (t === "compare") return inner(a.a) + " " + (f.op === "=" ? "==" : f.op) + " " + inner(a.b);
    if (t === "logic") return inner(a.a) + " " + f.op + " " + inner(a.b);
    if (t === "not") return "not " + inner(a.a);
    if (t === "random") return "math.random(" + expr(a.a) + ", " + expr(a.b) + ")";
    return call(n);
  }

  function walkBody(body, depth, base, out) {
    const list = body || [];
    const pad = "  ".repeat(depth);
    for (let i = 0; i < list.length; i++) {
      const n = list[i];
      const path = base ? base + "." + i : String(i);
      const t = n.type;
      const a = n.args || {};
      const f = n.fields || {};
      if (t === "repeat") {
        out.push({ text: pad + "for _ = 1, " + expr(a.n) + " do", path: path, exprOwner: true });
        walkBody(n.body, depth + 1, path + ".body", out);
        out.push({ text: pad + "end", path: path, exprOwner: false });
      } else if (t === "forever") {
        out.push({ text: pad + "while true do", path: path, exprOwner: true });
        walkBody(n.body, depth + 1, path + ".body", out);
        out.push({ text: pad + "end", path: path, exprOwner: false });
      } else if (t === "while") {
        out.push({ text: pad + "while " + expr(a.cond) + " do", path: path, exprOwner: true });
        walkBody(n.body, depth + 1, path + ".body", out);
        out.push({ text: pad + "end", path: path, exprOwner: false });
      } else if (t === "if") {
        out.push({ text: pad + "if " + expr(a.cond) + " then", path: path, exprOwner: true });
        walkBody(n.body, depth + 1, path + ".body", out);
        out.push({ text: pad + "end", path: path, exprOwner: false });
      } else if (t === "if_else") {
        out.push({ text: pad + "if " + expr(a.cond) + " then", path: path, exprOwner: true });
        walkBody(n.body, depth + 1, path + ".body", out);
        out.push({ text: pad + "else", path: path, exprOwner: false });
        walkBody(n.else_body, depth + 1, path + ".else_body", out);
        out.push({ text: pad + "end", path: path, exprOwner: false });
      } else if (t === "set_var") {
        out.push({ text: pad + name(f.name) + " = " + expr(a.value), path: path, exprOwner: true });
      } else if (t === "change_var") {
        out.push({ text: pad + name(f.name) + " = " + name(f.name) + " + " + inner(a.by), path: path, exprOwner: true });
      } else {
        out.push({ text: pad + call(n), path: path, exprOwner: true });
      }
    }
    return out;
  }

  function lines(program) {
    const body = program && program.body ? program.body : [];
    return walkBody(body, 0, "", []);
  }

  function text(program) {
    return lines(program).map(function (line) { return line.text; }).join("\n");
  }

  window.CodebotLua = { text: text, lines: lines };
})();
