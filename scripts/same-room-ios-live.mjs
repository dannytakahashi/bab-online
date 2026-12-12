#!/usr/bin/env node
// same-room-ios-live.mjs: the host side of iOSClient/BABOnlineUITests/LiveSameRoomTests
// (docs/claude/voice.md "Same room"); never production. The iOS app (a Debug build on a
// simulator) and three headless Chromium pages (the fake microphone, --mute-audio) sit in one
// casual lobby with voice on, then at its table; Same room is driven from both sides and every
// check reads state, never sound: a page's <audio> element per remote player (.muted, the page's
// mute and Same room decision; .volume 0 alone is the noise gate while that person is quiet),
// the app's DEBUG probe (`-meshProbeFile <ctl>/ios-probe.json`: each remote track's isEnabled,
// sampled every 50 ms, and every Same room pill and toast that showed).
//
// Runs a private server behind scripts/persist-live-proxy.js (the app's and the pages' origin is
// the proxy), so a deploy hand-off (a new instance, a new bootId) can be done mid-run, as the
// web's live checks do. Steps: (b) the app marks page B, (a) page A marks the app and (c) the
// app's note's Undo removes only that link, A marks the app again, (d) lobby -> game, (e) the app
// backgrounded and foregrounded, every socket cut and reconnected, (f) a deploy.
//
//   MONGO_URI=mongodb://127.0.0.1:<38xxx> BAB_IOS_PASS=<the app account's password> \
//   node scripts/same-room-ios-live.mjs --port <38xxx> --db <db> --ctl <TEST_RUNNER_BAB_LIVE_CTL> \
//       --ios-user <name> --playwright <dir whose node_modules has playwright>
//
// Seeds the app's account (that password, memory only) and the pages' (random passwords, saved
// sessions); start the UI test once `<ctl>/ios-seeded` exists, and write `<ctl>/ui-ended` when it
// ends. Results in <ctl>/results.json, the log in <ctl>/host.log, page screenshots in
// <ctl>/web-*.png. Prints no password or token.
import { createRequire } from 'node:module';
import { randomBytes } from 'node:crypto';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const WT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(path.join(WT, 'package.json'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const o = { port: 0, db: null, ctl: null, iosUser: null, playwright: null };
const av = process.argv.slice(2);
for (let i = 0; i < av.length; i += 2) {
    const k = av[i].replace(/^--/, '').replace(/-(\w)/g, (_, c) => c.toUpperCase());
    o[k] = k === 'port' ? Number(av[i + 1]) : av[i + 1];
}
if (!process.env.MONGO_URI || !/:38\d\d\d\b/.test(process.env.MONGO_URI)) throw new Error('MONGO_URI: a private 38xxx mongod');
if (!(o.port >= 38100 && o.port <= 38896)) throw new Error('--port: 38100-38896 (the next three ports are the instances)');
if (!o.db || o.db.toLowerCase() === 'babonline') throw new Error('--db: never babonline');
if (!o.ctl || !o.iosUser || !process.env.BAB_IOS_PASS) throw new Error('--ctl, --ios-user and BAB_IOS_PASS are required');
fs.mkdirSync(o.ctl, { recursive: true });

const T0 = Date.now();
const logf = fs.createWriteStream(path.join(o.ctl, 'host.log'));
const log = (...a) => {
    const s = `[${((Date.now() - T0) / 1000).toFixed(1).padStart(6)}] ${a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')}`;
    console.log(s); logf.write(s + '\n');
};
const results = [];
const check = (name, ok, detail) => { results.push({ name, ok: !!ok, detail }); log(`${ok ? 'PASS' : 'FAIL'} ${name}`, detail ?? ''); };

// ---- server instances behind the proxy
const CTL = path.join(o.ctl, 'proxy');
fs.mkdirSync(CTL, { recursive: true });
const inst = {};
let instN = 0;
function startInst(port) {
    instN++;
    const env = { ...process.env, BAB_LIVE_PORT: String(port), BAB_LIVE_DB: o.db, DB_NAME: o.db, NODE_ENV: 'development',
        LOG_LEVEL: 'debug', LIVE_PERSIST: 'on', AMBIENT_BOTS: 'false', RAILWAY_DEPLOYMENT_ID: `dep${instN}` };
    delete env.PORT;
    const child = spawn(process.execPath, ['-r', './scripts/ios-live-resume-preload.js', 'server/index.js'], { cwd: WT, env, stdio: ['ignore', 'pipe', 'pipe'] });
    const f = fs.createWriteStream(path.join(o.ctl, `server${instN}-${port}.log`));
    child.stdout.pipe(f); child.stderr.pipe(f);
    inst[port] = child;
    return child;
}
async function readyOn(port) {
    for (let i = 0; i < 480; i++) {
        if (inst[port].exitCode !== null) throw new Error(`instance ${port} exited`);
        try { if ((await fetch(`http://127.0.0.1:${port}/ready`)).ok) return; } catch { /* not yet */ }
        await sleep(250);
    }
    throw new Error(`instance ${port} not ready`);
}
async function stopInst(port) {
    const c = inst[port];
    if (!c || c.exitCode !== null) return;
    c.kill('SIGTERM');
    for (let i = 0; i < 250 && c.exitCode === null; i++) await sleep(100);
    if (c.exitCode === null) c.kill('SIGKILL');
}
async function route(port) {
    fs.writeFileSync(path.join(CTL, 'proxy-target'), String(port));
    for (let i = 0; i < 50; i++) {
        try { if (fs.readFileSync(path.join(CTL, 'proxy-target.ack'), 'utf8').includes(String(port))) return; } catch { /* not yet */ }
        await sleep(100);
    }
    log('proxy ack not seen (continuing)');
}
async function deploy(from, to) {
    startInst(to);
    await readyOn(to);
    await route(to);
    log(`routed to ${to}; SIGTERM ${from} in 3 s`);
    await sleep(3000);
    await stopInst(from);
    log(`${from} exited ${inst[from].exitCode}`);
}
async function proxyCut() {
    fs.rmSync(path.join(CTL, 'proxy-cut.ack'), { force: true });
    fs.writeFileSync(path.join(CTL, 'proxy-cut'), '1');
    for (let i = 0; i < 50; i++) { if (fs.existsSync(path.join(CTL, 'proxy-cut.ack'))) break; await sleep(100); }
    log('proxy cut', fs.existsSync(path.join(CTL, 'proxy-cut.ack')) ? fs.readFileSync(path.join(CTL, 'proxy-cut.ack'), 'utf8').trim() : 'no ack');
}

async function seed(names) {
    const { MongoClient } = require('mongodb');
    const bcrypt = require('bcryptjs');
    const { issueSession } = require(path.join(WT, 'server/utils/sessionTokens.js'));
    const c = new MongoClient(process.env.MONGO_URI); await c.connect();
    try {
        await c.db(o.db).dropDatabase();
        const users = c.db(o.db).collection('users');
        const stats = { wins: 0, losses: 0, gamesPlayed: 0, totalPoints: 0, totalTricksBid: 0, totalTricksTaken: 0 };
        await users.insertOne({ username: o.iosUser, password: bcrypt.hashSync(process.env.BAB_IOS_PASS, 4), profilePic: 9, tutorial: 'done', stats });
        const out = [];
        for (const [i, username] of names.entries()) {
            const s = issueSession(null);
            await users.insertOne({ username, password: bcrypt.hashSync(randomBytes(12).toString('hex'), 4), sessionTokens: s.update.$set.sessionTokens, profilePic: 1 + i, tutorial: 'done', stats });
            out.push({ username, token: s.token });
        }
        return out;
    } finally { await c.close(); }
}

// ---- in the page, before its scripts (as the web's own live checks)
function instrument({ username, token }) {
    try { localStorage.setItem('bab.savedSession', JSON.stringify({ username, sessionToken: token })); } catch { /* */ }
    const P = window.__sr = { pcs: [], names: {}, sr: [], ui: [], tl: [] };
    const Orig = window.RTCPeerConnection;
    const W = function (...a) { const pc = new Orig(...a); P.pcs.push({ pc, remote: null }); return pc; };
    W.prototype = Orig.prototype; Object.setPrototypeOf(W, Orig); window.RTCPeerConnection = W;
    const parse = (data) => { if (typeof data !== 'string') return null; const m = /^42\d*(\[.*)$/s.exec(data); if (!m) return null; try { return JSON.parse(m[1]); } catch { return null; } };
    const OrigWS = window.WebSocket;
    const send = OrigWS.prototype.send;
    OrigWS.prototype.send = function (data) {
        const a = parse(data);
        if (a && (a[0] === 'voiceOffer' || a[0] === 'voiceAnswer') && a[1]) {
            const sdp = (a[1].offer || a[1].answer)?.sdp;
            const rec = P.pcs.find((r) => r.pc.localDescription && r.pc.localDescription.sdp === sdp);
            if (rec) rec.remote = a[1].targetSocketId;
        }
        return send.call(this, data);
    };
    const onIn = (ev) => {
        const a = parse(ev.data); if (!a) return;
        const [name, d] = a;
        if (!d || typeof d !== 'object') return;
        if (name === 'voicePeerList') (d.peers || []).forEach((p) => { P.names[p.socketId] = p.username; });
        else if (name === 'voicePeerJoined' && d.username) P.names[d.socketId] = d.username;
        else if (name === 'voiceOffer' && d.username) P.names[d.fromSocketId] = d.username;
        else if (name === 'voiceSameRoom') P.sr.push([Date.now(), d]);
    };
    const WS = function (...a) { const ws = new OrigWS(...a); ws.addEventListener('message', onIn); return ws; };
    WS.prototype = OrigWS.prototype; Object.assign(WS, { CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3 }); window.WebSocket = WS;
    window.__audio = () => {
        const els = [...document.querySelectorAll('audio')];
        const out = {};
        for (const r of P.pcs) {
            const pc = r.pc;
            if (pc.connectionState === 'closed' || pc.signalingState === 'closed') continue;
            const ids = pc.getReceivers().map((x) => x.track).filter(Boolean).map((x) => x.id);
            const el = els.find((e) => e.srcObject && e.srcObject.getTracks().some((x) => ids.includes(x.id)));
            const user = P.names[r.remote] || `?${r.remote}`;
            out[user] = { conn: pc.connectionState, el: !!el, muted: el ? el.muted : null, volume: el ? el.volume : null };
        }
        return out;
    };
    let last = '';
    setInterval(() => {
        try {
            const a = window.__audio();
            const s = JSON.stringify(Object.fromEntries(Object.entries(a).map(([u, v]) => [u, v.el ? (v.muted ? 'M' : 'P') : '-'])));
            if (s !== last) { last = s; P.tl.push([Date.now(), s]); }
        } catch { /* */ }
        const seen = P.seen || (P.seen = new WeakMap());
        for (const n of document.querySelectorAll('.same-room-notice__text, .kit-toast__text')) {
            if (seen.get(n) !== n.textContent) { seen.set(n, n.textContent); P.ui.push([Date.now(), n.className.includes('same-room') ? 'notice' : 'toast', n.textContent]); }
        }
    }, 50);
}

const pages = {};
const N = {}; // key -> username ('I' is the app)
const keyOf = (u) => Object.keys(N).find((k) => N[k] === u) || u;

// ---- the app: commands and the probe
let cmdN = 0;
async function ios(action, extra = {}, timeoutMs = 150000) {
    cmdN++;
    const done = path.join(o.ctl, `done-${cmdN}.json`);
    fs.writeFileSync(path.join(o.ctl, `cmd-${cmdN}.json`), JSON.stringify({ action, ...extra }));
    const end = Date.now() + timeoutMs;
    while (Date.now() < end) {
        if (fs.existsSync(path.join(o.ctl, 'ui-ended'))) break;
        if (fs.existsSync(done)) {
            const r = JSON.parse(fs.readFileSync(done, 'utf8'));
            log(`app ${action}${extra.user ? ` ${keyOf(extra.user)}` : ''}: ${r.ok ? 'ok' : 'NOT OK'} ${r.detail}`);
            return r;
        }
        await sleep(200);
    }
    log(`app ${action}: no answer`);
    return { ok: false, detail: 'no answer' };
}
function probe() {
    try { return JSON.parse(fs.readFileSync(path.join(o.ctl, 'ios-probe.json'), 'utf8')); } catch { return null; }
}
const iosT = (sec) => Math.round(sec * 1000);

async function audio(k) { return pages[k].page.evaluate(() => window.__audio()); }
/** The state of `who` as heard by `k`: 'plays' | 'silent' | a description of anything else. */
async function heard(k, who) {
    if (k === 'I') {
        const p = probe();
        const v = p?.playback?.[N[who]];
        if (v === 'on') return 'plays';
        if (v === 'off') return 'silent';
        return `probe ${JSON.stringify(v ?? null)}`;
    }
    const a = (await audio(k))[N[who]];
    // `muted` is the page's decision (a hand mute or Same room); `volume` 0 alone is the noise
    // gate closed while that person is quiet (the simulator's microphone is silent)
    if (a && a.el && a.muted === false) return 'plays';
    if (a && a.el && a.muted === true) return 'silent';
    return `page ${JSON.stringify(a ?? null)}`;
}
async function expectAudio(label, expect, timeoutMs = 6000) {
    const end = Date.now() + timeoutMs;
    let bad = [];
    for (;;) {
        bad = [];
        for (const [k, m] of Object.entries(expect)) {
            for (const [w, want] of Object.entries(m)) {
                const got = await heard(k, w);
                if (got !== want) bad.push(`${k} hears ${w}: want ${want}, got ${got}`);
            }
        }
        if (!bad.length || Date.now() > end) break;
        await sleep(250);
    }
    check(`audio: ${label}`, bad.length === 0, bad.length ? bad : undefined);
}
const everyone = ['I', 'A', 'B', 'C'];
/** Each listener's expectation from a set of groups (people in one group are silent to each other). */
function byGroups(groups) {
    const out = {};
    for (const k of everyone) {
        out[k] = {};
        for (const w of everyone) {
            if (w === k) continue;
            out[k][w] = groups.some((g) => g.includes(k) && g.includes(w)) ? 'silent' : 'plays';
        }
    }
    return out;
}

/** The app's playback over [since, now]: did any of `users` play for one sample? */
function iosBlips(users, since) {
    const p = probe();
    const tl = p?.timeline || [];
    const before = tl.filter((e) => iosT(e.t) < since).at(-1);
    const win = (before ? [before] : []).concat(tl.filter((e) => iosT(e.t) >= since));
    const blips = [];
    for (const e of win) for (const u of users) if (String(e.p[N[u]] || '').startsWith('on')) blips.push(`${iosT(e.t) - since} ms: ${u} on`);
    return { blips, timeline: win.map((e) => `${Math.max(0, iosT(e.t) - since)}:${Object.entries(e.p).map(([u, v]) => `${keyOf(u)}=${v}`).join(',')}`) };
}
async function webBlips(k, users, since) {
    const tl = await pages[k].page.evaluate(() => window.__sr.tl);
    const before = tl.filter(([ts]) => ts < since).at(-1);
    const win = (before ? [before] : []).concat(tl.filter(([ts]) => ts >= since));
    const blips = [];
    for (const [ts, s] of win) { const st = JSON.parse(s); for (const u of users) if (st[N[u]] === 'P') blips.push(`${ts - since} ms: ${u} plays`); }
    return { blips, timeline: win.map(([ts, s]) => `${Math.max(0, ts - since)}:${Object.entries(JSON.parse(s)).map(([u, v]) => `${keyOf(u)}=${v}`).join(',')}`) };
}
function iosNotices(since) {
    return (probe()?.notices || []).filter((n) => iosT(n.t) >= since).map((n) => `${n.kind}: ${n.text}${n.primary ? ` [${n.primary}${n.secondary ? `|${n.secondary}` : ''}]` : ''}`);
}
async function webUi(k, since) {
    return (await pages[k].page.evaluate(() => window.__sr.ui)).filter(([ts]) => ts >= since).map(([, kind, text]) => `${kind}: ${text}`);
}
async function webNotice(k, re, ms = 6000) {
    const end = Date.now() + ms;
    while (Date.now() < end) {
        const n = await pages[k].page.evaluate(() => {
            const e = document.querySelector('.same-room-notice');
            return e ? { text: e.querySelector('.same-room-notice__text')?.textContent, buttons: [...e.querySelectorAll('button')].map((b) => b.textContent) } : null;
        });
        if (n && re.test(n.text)) return n;
        await sleep(150);
    }
    return null;
}
async function waitFor(label, fn, ms = 10000) {
    const end = Date.now() + ms;
    while (Date.now() < end) { if (await fn()) return true; await sleep(200); }
    log(`timed out waiting for ${label}`);
    return false;
}
async function webMark(k, who) {
    const p = pages[k].page;
    if (!(await p.locator('#voice-overlay-players').count())) {
        await p.click('#voice-device-btn');
        await p.click('#voice-panel-item');
        await p.waitForSelector('#voice-overlay-players .voice-row');
    }
    const row = p.locator('#voice-overlay-players .voice-row', { has: p.locator('.voice-row__name', { hasText: N[who] }) });
    const btn = row.locator('.voice-row__same-room');
    await btn.waitFor({ state: 'visible', timeout: 8000 });
    const before = await btn.getAttribute('aria-pressed');
    await btn.click();
    await sleep(200);
    log(`${k} marks ${who} on the web: aria-pressed ${before} -> ${await btn.getAttribute('aria-pressed')}, label "${await btn.getAttribute('aria-label')}"`);
    await p.keyboard.press('Escape');
    await sleep(200);
}
async function webShot(k, name) {
    const file = path.join(o.ctl, `web-${name}.png`);
    await pages[k].page.screenshot({ path: file });
    log(`screenshot ${file}`);
}

async function main() {
    const pw = o.playwright ? createRequire(path.join(o.playwright, 'package.json')) : require;
    const { chromium } = pw('playwright');
    const run = randomBytes(2).toString('hex');
    N.I = o.iosUser;
    for (const k of ['A', 'B', 'C']) N[k] = `sr${run}${k.toLowerCase()}w`;
    const accts = await seed([N.A, N.B, N.C]);
    log('names', N);
    const P1 = o.port + 1, P2 = o.port + 2;
    const proxy = spawn(process.execPath, ['scripts/persist-live-proxy.js', '--listen', String(o.port), '--ctl', CTL, '--target', String(P1)],
        { cwd: WT, stdio: ['ignore', fs.openSync(path.join(o.ctl, 'proxy.log'), 'w'), fs.openSync(path.join(o.ctl, 'proxy.log'), 'a')] });
    startInst(P1);
    await readyOn(P1);
    fs.writeFileSync(path.join(o.ctl, 'ios-seeded'), 'ok');
    log(`server ready behind the proxy on ${o.port}; waiting for the app's lobby`);
    const browser = await chromium.launch({ headless: true, args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--autoplay-policy=no-user-gesture-required', '--mute-audio'] });
    try {
        const ended = () => fs.existsSync(path.join(o.ctl, 'ui-ended'));
        await waitFor('the app lobby', () => fs.existsSync(path.join(o.ctl, 'ios-lobby')) || ended(), 600000);
        if (!fs.existsSync(path.join(o.ctl, 'ios-lobby'))) throw new Error('the app never made a lobby');
        const IP = { A: '203.0.113.21', B: '203.0.113.22', C: '203.0.113.23' };
        for (const [i, k] of ['A', 'B', 'C'].entries()) {
            const ctx = await browser.newContext({ permissions: ['microphone'], viewport: { width: 1280, height: 800 }, extraHTTPHeaders: { 'x-real-ip': IP[k] } });
            await ctx.addInitScript(instrument, accts[i]);
            const page = await ctx.newPage();
            page.on('pageerror', (e) => log(`[${k}] pageerror ${e.message}`));
            await page.goto(`http://127.0.0.1:${o.port}`);
            pages[k] = { page, ctx };
            await page.waitForSelector('#createGameBtn', { timeout: 30000 });
            const join = page.locator('#mainRoomLobbyList button', { hasText: 'Join' }).first();
            await join.waitFor({ timeout: 30000 }); await join.click();
            await page.waitForSelector('#lobbyReadyBtn', { timeout: 20000 });
            await sleep(800);
        }
        await ios('unmute');
        // everyone hears everyone (the app's mic on, so each page has its track)
        await waitFor('the mesh', async () => {
            for (const k of everyone) for (const w of everyone) if (k !== w && (await heard(k, w)) !== 'plays') return false;
            return true;
        }, 45000);
        await sleep(2000);
        await expectAudio('lobby: everyone plays everyone', byGroups([]), 4000);
        const p0 = probe();
        check('app: Same room available, no group', p0?.available === true && p0.members.length === 0, { available: p0?.available, members: p0?.members, bootId: p0?.bootId });
        await ios('shot', { name: 'ios-1-mesh' });

        // (b) the app marks B from its voice panel
        let since = Date.now();
        await ios('house', { user: N.B, shot: 'ios-2-house-B' });
        const nb = await webNotice('B', /marked you/);
        check('(b) B gets the note "<app> marked you as in the same room." [Undo]', nb && nb.text === `${N.I} marked you as in the same room.` && nb.buttons.includes('Undo'), nb);
        await webShot('B', 'b-note');
        await expectAudio('(b) the app and B stop playing each other; A and C play both', byGroups([['I', 'B']]));
        check('(b) the app shows no note of its own', iosNotices(since).length === 0, iosNotices(since));

        // (a) A marks the app on the web
        since = Date.now();
        await webMark('A', 'I');
        await waitFor('the app note', () => iosNotices(since).some((s) => s.includes('marked you')), 6000);
        const na = iosNotices(since);
        check('(a) the app shows "<A> marked you as in the same room." [Undo]', na.includes(`pill: ${N.A} marked you as in the same room. [Undo]`), na);
        // (the note shows 8 s: keep this short so Undo still finds it)
        await expectAudio('(a) group {A, app, B}: A and the app stop playing each other; C plays all', byGroups([['I', 'A', 'B']]), 2500);

        // (c) Undo on the app's note: only the A-app link goes
        since = Date.now();
        const u = await ios('undo', { shot: 'ios-3-note-A' });
        check('(c) the app\'s note had Undo and closed on it', u.ok && u.detail.includes('[Undo]'), u.detail);
        await expectAudio('(c) after Undo: only {app, B} stays together', byGroups([['I', 'B']]), 6000);
        const pc = probe();
        check('(c) the app\'s group is [B]', JSON.stringify(pc?.members) === JSON.stringify([N.B]), pc?.members);
        // (a toast on the web, not the two-button notice)
        await waitFor('A\'s removal note', async () => (await webUi('A', since)).some((x) => x.includes('turned off Same room')), 5000);
        const uA = await webUi('A', since);
        check('(c) A is told "<app> turned off Same room with you."', uA.includes(`toast: ${N.I} turned off Same room with you.`), uA);
        await webShot('A', 'c-undo-note');
        log('B ui after A marked the app, then Undo', await webUi('B', since - 8000));
        log('app notices after Undo', iosNotices(since));

        // A marks the app again: the group {A, app, B} for the rest
        since = Date.now();
        await webMark('A', 'I');
        await expectAudio('group {A, app, B} again', byGroups([['I', 'A', 'B']]), 6000);
        await sleep(9500); // the app's note times out (8 s)

        // (d) lobby -> game
        since = Date.now();
        for (const k of ['A', 'B', 'C']) { await pages[k].page.click('#lobbyReadyBtn').catch((e) => log(`${k} ready: ${e.message}`)); await sleep(300); }
        const r = await ios('ready');
        check('(d) the game started on the app', r.ok, r.detail);
        await sleep(5000);
        await expectAudio('(d) at the table: group {A, app, B} kept, C plays all', byGroups([['I', 'A', 'B']]), 15000);
        let ib = iosBlips(['A', 'B'], since);
        log('app playback over lobby -> game', ib.timeline);
        check('(d) the app never played A or B over lobby -> game', ib.blips.length === 0, ib.blips);
        for (const k of ['A', 'B']) {
            const wb = await webBlips(k, ['I', 'A', 'B'].filter((x) => x !== k), since);
            log(`${k} playback over lobby -> game`, wb.timeline);
            check(`(d) ${k} never played the group over lobby -> game`, wb.blips.length === 0, wb.blips);
        }
        await ios('shot', { name: 'ios-4-game' });

        // (e) the app in the background and back
        since = Date.now();
        const bg = await ios('background', { seconds: 10 });
        check('(e) the app went to the background and came back', bg.ok, bg.detail);
        await sleep(4000);
        await expectAudio('(e) after background / foreground: group kept', byGroups([['I', 'A', 'B']]), 15000);
        ib = iosBlips(['A', 'B'], since);
        log('app playback over background / foreground', ib.timeline);
        check('(e) the app never played A or B over background / foreground', ib.blips.length === 0, ib.blips);
        check('(e) no Same room notes on the app', !iosNotices(since).some((s) => /marked|turned off|same room/i.test(s)), iosNotices(since));

        // (e) every socket cut and reconnected
        since = Date.now();
        const bootBefore = probe()?.bootId;
        await proxyCut();
        await sleep(12000);
        await expectAudio('(e) after a socket cut: group kept', byGroups([['I', 'A', 'B']]), 20000);
        ib = iosBlips(['A', 'B'], since);
        log('app playback over the socket cut', ib.timeline);
        check('(e) the app never played A or B over the socket cut', ib.blips.length === 0, ib.blips);
        check('(e) the same bootId after the cut', probe()?.bootId === bootBefore, { before: bootBefore, after: probe()?.bootId });
        for (const k of ['A', 'B']) {
            const wb = await webBlips(k, ['I', 'A', 'B'].filter((x) => x !== k), since);
            log(`${k} playback over the socket cut`, wb.timeline);
            check(`(e) ${k} never played the group over the socket cut`, wb.blips.length === 0, wb.blips);
        }
        check('(e) no Same room notes on the app over the cut', !iosNotices(since).some((s) => /marked|turned off|same room/i.test(s)), iosNotices(since));

        // (f) a deploy hand-off: a new instance, a new bootId
        since = Date.now();
        const oldBoot = probe()?.bootId;
        await deploy(P1, P2);
        await sleep(30000);
        await expectAudio('(f) after the deploy: group {A, app, B} kept', byGroups([['I', 'A', 'B']]), 20000);
        const pf = probe();
        check('(f) the app has the new bootId and group [A, B]', pf?.bootId && pf.bootId !== oldBoot && JSON.stringify(pf.members) === JSON.stringify([N.A, N.B].sort()),
            { old: oldBoot, now: pf?.bootId, members: pf?.members, sameRoom: pf?.sameRoom });
        ib = iosBlips(['A', 'B'], since);
        log('app playback over the deploy', ib.timeline);
        check('(f) no playback blip on the app over the deploy', ib.blips.length === 0, ib.blips);
        const fn = iosNotices(since);
        log('app notices over the deploy', fn);
        check('(f) no Same room note or refusal on the app over the deploy', !fn.some((s) => /marked|turned off|same room|isn't available/i.test(s)), fn);
        for (const k of ['A', 'B']) {
            const wb = await webBlips(k, ['I', 'A', 'B'].filter((x) => x !== k), since);
            log(`${k} playback over the deploy`, wb.timeline);
            check(`(f) ${k} never played the group over the deploy`, wb.blips.length === 0, wb.blips);
            const ui = await webUi(k, since);
            check(`(f) ${k}: no Same room note over the deploy`, !ui.some((s) => /marked you|turned off|now in the same room|isn't available/.test(s)), ui);
        }
        await ios('shot', { name: 'ios-5-after-deploy' });
        await webShot('C', 'f-after-deploy');
    } finally {
        const sum = { pass: results.filter((x) => x.ok).length, fail: results.filter((x) => !x.ok).map((x) => x.name) };
        log('SUMMARY', sum);
        fs.writeFileSync(path.join(o.ctl, 'results.json'), JSON.stringify({ names: N, results }, null, 2));
        await ios('stop', {}, 20000).catch(() => {});
        await browser.close();
        for (const port of Object.keys(inst)) await stopInst(Number(port));
        proxy.kill('SIGTERM');
    }
}
main().catch(async (e) => {
    log('ERROR', e.stack);
    for (const port of Object.keys(inst)) await stopInst(Number(port));
    process.exit(1);
});
