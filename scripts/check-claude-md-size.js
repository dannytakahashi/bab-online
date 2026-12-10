#!/usr/bin/env node
/**
 * Size budgets for the CLAUDE.md files that load into every Claude session that reads a file in
 * their folder. A file over its budget fails CI: it holds only what is true today and what
 * every session needs; detail goes to a `docs/claude/` file (never auto-loaded, listed in the
 * file's "Where to read" table) and a PR's reasoning and verification go in its PR body
 * (iOSClient/CLAUDE.md and server/CLAUDE.md, "Keeping this file current").
 *
 * Bytes stand in for tokens: about 3.5 bytes a token for this prose, so 52,000 bytes is
 * under 15,000 tokens. server/CLAUDE.md is held lower because a server session also loads the
 * root CLAUDE.md, which every session loads. The other budgets sit about 1,000 bytes above
 * each file's slimmed size, so a file grows only by what every session needs. Every tracked
 * CLAUDE.md has a budget here; a new one fails until it gets one.
 */
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const BUDGETS = {
    'CLAUDE.md': 32000,
    'contract/CLAUDE.md': 8000,
    'iOSClient/CLAUDE.md': 52000,
    'server/CLAUDE.md': 30000,
    'server/admin/CLAUDE.md': 20000,
    'server/demo/CLAUDE.md': 7000,
};

let failed = false;
const { execFileSync } = require('child_process');
const tracked = execFileSync('git', ['ls-files', '--cached', '--others', '--exclude-standard'], { cwd: ROOT, encoding: 'utf8' })
    .split('\n').filter((f) => /(^|\/)CLAUDE\.md$/.test(f) && fs.existsSync(path.join(ROOT, f)));
for (const file of tracked.filter((f) => !(f in BUDGETS))) {
    failed = true;
    console.log(`FAIL ${file}: no budget. Every CLAUDE.md loads into sessions on its own; add it to BUDGETS in scripts/check-claude-md-size.js at about its size plus 1,000 bytes.`);
}
for (const [file, max] of Object.entries(BUDGETS)) {
    const bytes = fs.statSync(path.join(ROOT, file)).size;
    const ok = bytes <= max;
    console.log(`${ok ? 'ok  ' : 'FAIL'} ${file}: ${bytes} bytes (budget ${max})`);
    if (!ok) {
        failed = true;
        console.log(`     Move detail to a docs/claude/ file with a "Where to read" row, and history to the PR body; do not raise the budget.`);
    }
}
process.exit(failed ? 1 : 0);
