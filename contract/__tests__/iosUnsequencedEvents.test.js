/**
 * iOS: an event ServerEvent.decode marks unsequenced (`seq = nil`) goes
 * around the seq gate, so nothing else routes it: it must be listed in
 * GameSocketHandler.events, or the store never sees it. SeqCoverageTests
 * (XCTest) covers only the sequenced events (ContractSeq.events), and it runs
 * only in the macOS workflow; this reads the two Swift files on every CI run.
 * The rule: iOSClient/CLAUDE.md ("Unsequenced events").
 */

const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..', '..');
const SERVER_EVENT = 'iOSClient/BABOnline/Networking/Wire/ServerEvent.swift';
const HANDLER = 'iOSClient/BABOnline/Networking/Handlers/GameSocketHandler.swift';

/** Swift comments blanked (newlines kept, so offsets and lines hold); string literals kept. */
function stripComments(src) {
    return src.replace(/"(?:[^"\\\n]|\\.)*"|\/\/[^\n]*|\/\*[\s\S]*?\*\//g, (m) => (m[0] === '"' ? m : m.replace(/[^\n]/g, ' ')));
}

const lineAt = (src, offset) => src.slice(0, offset).split('\n').length;

/**
 * The events ServerEvent.decode's `switch name` decodes with `seq = nil`:
 * [{name, line}]. A case's body runs to the next `case "` or `default:`.
 */
function unsequencedCases(swift) {
    const src = stripComments(swift);
    const start = src.indexOf('switch name {');
    if (start === -1) throw new Error(`${SERVER_EVENT}: no \`switch name {\` (ServerEvent.decode moved?): update this test`);
    const end = src.indexOf('default:', start);
    if (end === -1) throw new Error(`${SERVER_EVENT}: the \`switch name\` has no default: update this test`);
    const body = src.slice(start, end);
    const caseRe = /\bcase\s+((?:"\w+"\s*,\s*)*"\w+")\s*:/g;
    const heads = [...body.matchAll(caseRe)];
    const out = [];
    heads.forEach((m, i) => {
        const block = body.slice(m.index, i + 1 < heads.length ? heads[i + 1].index : body.length);
        if (!/\bseq\s*=\s*nil\b/.test(block)) return;
        for (const [, name] of m[1].matchAll(/"(\w+)"/g)) out.push({ name, line: lineAt(src, start + m.index) });
    });
    return out;
}

/** The names in GameSocketHandler's `static let events: [String] = [...]`. */
function handlerEvents(swift) {
    const src = stripComments(swift);
    const m = /static\s+let\s+events\s*:\s*\[String\]\s*=\s*\[([\s\S]*?)\]/.exec(src);
    if (!m) throw new Error(`${HANDLER}: no \`static let events: [String] = [...]\`: update this test`);
    return new Set([...m[1].matchAll(/SocketEvents\.Server\.(\w+)/g)].map((x) => x[1]));
}

/** One message per unsequenced event the handler does not route. */
function problems(serverEventSwift, handlerSwift) {
    const routed = handlerEvents(handlerSwift);
    return unsequencedCases(serverEventSwift).filter((c) => !routed.has(c.name)).map((c) =>
        `${SERVER_EVENT}:${c.line}: "${c.name}" decodes with seq = nil (unsequenced), so it bypasses the seq gate and must be routed by ` +
        `GameSocketHandler.events: add SocketEvents.Server.${c.name} to ${HANDLER} (rule: iOSClient/CLAUDE.md, unsequenced events)`);
}

const read = (rel) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

test('every event ServerEvent decodes unsequenced (seq = nil) is routed by GameSocketHandler.events', () => {
    const swift = read(SERVER_EVENT);
    // the parse still finds the known ones (a refactor that hides them fails here, not silently)
    expect(unsequencedCases(swift).map((c) => c.name)).toEqual(expect.arrayContaining(['spectatorsUpdated', 'bidClock', 'seatLeft']));
    const found = problems(swift, read(HANDLER));
    if (found.length) throw new Error(found.join('\n'));
});

describe('fault injection', () => {
    const serverEvent = `
        switch name {
        case "cardPlayed": event = .cardPlayed(try d(WirePayload.CardPlayed.self))
        // case "commented": seq = nil
        case "bidClock":
            event = .bidClock(try d(WirePayload.BidClock.self))
            seq = nil
        case "newThing", "otherThing":
            event = .newThing
            seq = nil /* unsequenced */
        default: return .failure(.unknownEvent(name))
        }`;
    const handler = (names) => `
        static let events: [String] = [
            SocketEvents.Server.cardPlayed, // SocketEvents.Server.otherThing
            ${names.map((n) => `SocketEvents.Server.${n}`).join(', ')},
        ]`;

    test('an unsequenced case missing from the handler is named with its file:line; a commented one is not a case', () => {
        expect(unsequencedCases(serverEvent).map((c) => c.name)).toEqual(['bidClock', 'newThing', 'otherThing']);
        const out = problems(serverEvent, handler(['bidClock', 'newThing']));
        expect(out).toHaveLength(1);
        expect(out[0]).toMatch(new RegExp(`^${SERVER_EVENT.replace(/\./g, '\\.')}:8: "otherThing" decodes with seq = nil`));
        expect(out[0]).toMatch(/iOSClient\/CLAUDE\.md/);
    });

    test('all routed passes; a name only in a handler comment does not count', () => {
        expect(problems(serverEvent, handler(['bidClock', 'newThing', 'otherThing']))).toEqual([]);
        expect(problems(serverEvent, handler(['bidClock', 'newThing']))).toHaveLength(1);
    });
});
