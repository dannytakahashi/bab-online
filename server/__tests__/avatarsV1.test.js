/**
 * client/assets/avatars/v1 is served with a one-year immutable cache
 * (server/staticAssets.js), so a deployed file never changes: every file
 * there keeps the sha256 in fixtures/avatars-v1.sha256.json, and the folder
 * gains and loses nothing. New or re-encoded art goes into avatars/v2
 * (docs/avatars.md, Stock art).
 */

'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const V1 = path.join(__dirname, '..', '..', 'client', 'assets', 'avatars', 'v1');
const MANIFEST = require('./fixtures/avatars-v1.sha256.json');

const WHY = 'avatars/v1 is immutable once deployed (a one-year immutable cache): new or re-encoded art goes into avatars/v2 (docs/avatars.md, Stock art)';

/** Each difference between the pinned manifest and the folder's {name: sha256}. */
function v1Changes(manifest, actual) {
    const out = [];
    for (const [name, hash] of Object.entries(manifest)) {
        if (!(name in actual)) out.push(`client/assets/avatars/v1/${name}: removed; ${WHY}`);
        else if (actual[name] !== hash) out.push(`client/assets/avatars/v1/${name}: changed; ${WHY}`);
    }
    for (const name of Object.keys(actual)) {
        if (!(name in manifest)) out.push(`client/assets/avatars/v1/${name}: added; ${WHY}`);
    }
    return out;
}

test('every avatars/v1 file keeps its pinned bytes, and the folder gains and loses nothing', () => {
    const actual = {};
    for (const name of fs.readdirSync(V1)) {
        if (name.startsWith('.')) continue; // .DS_Store and the like are never tracked
        actual[name] = crypto.createHash('sha256').update(fs.readFileSync(path.join(V1, name))).digest('hex');
    }
    expect(Object.keys(MANIFEST)).toHaveLength(83); // profile1..82 and frog
    expect(v1Changes(MANIFEST, actual)).toEqual([]);
});

test('a changed, removed or added file each fails', () => {
    const pinned = { 'a.webp': '1', 'b.webp': '2', 'c.webp': '3' };
    expect(v1Changes(pinned, { 'a.webp': '1', 'b.webp': 'x', 'd.webp': '4' }).map((v) => v.split(';')[0])).toEqual([
        'client/assets/avatars/v1/b.webp: changed',
        'client/assets/avatars/v1/c.webp: removed',
        'client/assets/avatars/v1/d.webp: added'
    ]);
    expect(v1Changes(pinned, { ...pinned })).toEqual([]);
});
