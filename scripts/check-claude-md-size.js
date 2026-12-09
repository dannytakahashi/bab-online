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
 * root CLAUDE.md. Add a file here once it has been slimmed to its budget.
 */
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const BUDGETS = {
    'iOSClient/CLAUDE.md': 52000,
    'server/CLAUDE.md': 45000,
};

let failed = false;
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
