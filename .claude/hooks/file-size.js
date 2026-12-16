// Claude Code PostToolUse hook (Write|Edit): keeps files small enough for small local models.
// Bryson 2026-12-14: "make sure and update memories and tooling so that anytime you've added these in the future you
// maintain this level of quality". Rules: altbryson.com/.claude/memory/workspace.md "SMALL FILES, HARD RULES".
// Code over 300 lines: warning to Claude. Over 400: blocking feedback (split it now). Memory/CLAUDE.md over 120 / 40.
// Lines over 160 characters (Bryson 2026-12-15, Stagedoor had 448-char lines): block when the count grows, else a nudge.
// The same file is copied into every repo's .claude/hooks/ (source of truth: altbryson.com/.claude/hooks/).
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
// Lines in the last commit (null for a new file), so an old big file only gets a nudge unless it grows.
const lastText = (f) => { try { return execFileSync('git', ['show', `HEAD:./${path.basename(f)}`], { cwd: path.dirname(f), stdio: ['ignore', 'pipe', 'ignore'] }).toString(); } catch { return null; } };
const before = (f) => { const t = lastText(f); return t === null ? null : t.split('\n').length; };
const LONG = 160;   // a line longer than this is hard for a small model to edit; URLs and data: URIs don't count
const longLines = (t) => t.split('\n').map((l, i) => [l, i + 1]).filter(([l]) => l.length > LONG && !/^\s*(\S*https?:\/\/\S+|.*data:[a-z]+\/)/.test(l)).map(([, i]) => i);
let input = '';
process.stdin.on('data', (d) => (input += d));
process.stdin.on('end', () => {
  let f;
  try { const j = JSON.parse(input); f = (j.tool_response && j.tool_response.filePath) || j.tool_input.file_path; } catch { return; }
  if (!f || !fs.existsSync(f)) return;
  const p = f.replace(/\\/g, '/');
  if (/(node_modules|\/lib\/|vendor|\.min\.|\/dist\/|\/data\/|archive\/|backup20)/.test(p)) return;
  const text = fs.readFileSync(f, 'utf8');
  if (/^\s*(\/\/|#|<!--)\s*GENERATED/i.test(text)) return;
  const n = text.split('\n').length;
  const isMemory = /\.claude\/memory\/.+\.md$/.test(p);
  const isClaudeMd = /(^|\/)CLAUDE\.md$/.test(p);
  const isCode = /\.(js|mjs|cjs|ts|tsx|jsx|css|scss|html|py|java|kt|sh)$/.test(p);
  let warn = null, block = false;
  if (isMemory && n > 120) warn = `memory file is ${n} lines (limit 120): split it by section (memory-lint: the page's Split button, or node memory-lint/cli.js --fix=split)`;
  else if (isClaudeMd && !/\.claude\//.test(p) && p.split('/').length > 3 && n > 40) warn = `folder CLAUDE.md is ${n} lines (limit 40): keep it to what is here, how to add one, what not to touch`;
  else if (isCode && n > 400) {
    const b = before(f);
    if (b !== null && n <= b) warn = `${n} lines, an old oversized file (hard stop 400). Don't grow it; plan a verbatim split (see brysonslife/local-llm/big-files.md)`;
    else { warn = `${n} lines (hard stop 400; was ${b === null ? 'new' : b}). Split it now between functions (never chop one across files); a big function gets redesigned as several small named functions; check before/after`; block = true; }
  }
  else if (isCode && n > 300) warn = `${n} lines (limit 300): split it before adding more`;
  if (!warn && isCode && !/\.html$/.test(p)) {   // html pages hold long markup lines; the rule is for code
    const now = longLines(text), t0 = lastText(f), was = t0 === null ? 0 : longLines(t0).length;
    if (now.length) {
      warn = `has ${now.length} line(s) over ${LONG} characters (lines ${now.slice(0, 8).join(', ')}${now.length > 8 ? ', …' : ''}; was ${was}). Break each into short statements`;
      block = now.length > was;
    }
  }
  if (!warn) return;
  const msg = `SMALL FILES RULE: ${p} ${warn.startsWith("has ") ? "" : "is "}${warn}. See altbryson.com/.claude/memory/workspace.md.`;
  process.stdout.write(JSON.stringify(block
    ? { decision: 'block', reason: msg }
    : { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: msg } }));
});
