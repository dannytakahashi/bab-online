/**
 * Server reply texts the iOS client compares against (iOS 1.2.2). The replies carry no
 * code, so the app matches the words: changing one here without the Swift copy turns a
 * bot's "No Profile" into a generic failure, or stops the as-typed password resend.
 */

const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..', '..', '..');
const read = (file) => fs.readFileSync(path.join(ROOT, file), 'utf8');
const swiftString = (source, name) => {
    const m = source.match(new RegExp(`static let ${name} = "([^"]*)"`));
    return m ? m[1] : null;
};

describe('reply texts iOS matches on', () => {
    const auth = read('server/socket/authHandlers.js');
    const profile = read('server/socket/profileHandlers.js');
    const rules = read('iOSClient/BABOnline/State/AccountRules.swift');
    const profileState = read('iOSClient/BABOnline/State/ProfileState.swift');

    test('signInResponse: wrong name or password', () => {
        const text = swiftString(rules, 'signInRefused');
        expect(text).toBe('Invalid username or password!');
        expect(auth).toContain(`message: '${text}'`);
    });

    test('changePasswordResponse: wrong current password', () => {
        const text = swiftString(rules, 'wrongCurrentPassword');
        expect(text).toBeTruthy();
        expect(auth).toContain(`const WRONG_CURRENT_PASSWORD_MESSAGE = '${text}';`);
    });

    test('playerProfileResponse: no such player', () => {
        const text = swiftString(profileState, 'playerNotFound');
        expect(text).toBe('Player not found');
        expect(profile).toContain(`message: '${text}'`);
    });

    test('Take back control: the paused table\'s hold, and refusals of other typed lines', () => {
        const takeBack = read('iOSClient/BABOnline/State/Table/TakeBack.swift');
        const held = swiftString(takeBack, 'heldLine');
        expect(held).toBeTruthy();
        expect(read('server/socket/seatLifecycle.js')).toContain(`const HELD_LINE = '${held}';`);
        const chat = read('server/socket/chatHandlers.js');
        const m = takeBack.match(/static let otherLinePrefixes = \[([^\]]*)\]/);
        expect(m).toBeTruthy();
        const prefixes = [...m[1].matchAll(/"([^"]*)"/g)].map((x) => x[1]);
        expect(prefixes.length).toBeGreaterThan(0);
        for (const prefix of prefixes) {
            expect(chat).toMatch(new RegExp(`sendError\\(io, game, socket, [\`']${prefix.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`));
        }
    });

    test('gameDetailResponse: no such game, or not the asker\'s', () => {
        const text = swiftString(read('iOSClient/BABOnline/State/GameHistoryState.swift'), 'gameNotFound');
        expect(text).toBe('Game not found');
        expect(read('server/socket/historyHandlers.js')).toContain(`fail('${text}')`);
    });
});

/**
 * Numbers iOS keeps in step with the server or the web. Each row names the two
 * sides; a failure means one side changed without the other.
 */
describe('numbers iOS keeps in step', () => {
    const swiftNumber = (file, name) => {
        const m = read(file).match(new RegExp(`static (?:let|var) ${name}(?:: [A-Za-z]+)? = (\\d+(?:\\.\\d+)?)\\b`));
        if (!m) throw new Error(`${file}: no \`static let|var ${name} = <number>\`; update this check if it moved`);
        return Number(m[1]);
    };
    const jsNumber = (file, name) => {
        const m = read(file).match(new RegExp(`^(?:export )?const ${name} = (\\d+);`, 'm'));
        if (!m) throw new Error(`${file}: no \`const ${name} = <number>;\`; update this check if it moved`);
        return Number(m[1]);
    };
    const inStep = (rule, ok) => expect({ rule, ok }).toEqual({ rule, ok: true });

    afterAll(() => require('../rateLimiter').shutdown());

    test('profile prefetch stays under the server\'s getPlayerProfile limit', () => {
        const { max, windowMs } = require('../rateLimiter').limits.getPlayerProfile;
        const budget = swiftNumber('iOSClient/BABOnline/State/ProfileState.swift', 'prefetchBudget');
        const window = swiftNumber('iOSClient/BABOnline/State/ProfileState.swift', 'budgetWindow');
        inStep(`ProfileState.swift prefetchBudget (${budget}) must stay below server/socket/rateLimiter.js getPlayerProfile max (${max}), so opens keep room (iOSClient/CLAUDE.md; docs/claude/ios-screens.md, Instant profiles)`, budget < max);
        inStep(`ProfileState.swift budgetWindow (${window} s) must be at least rateLimiter.js getPlayerProfile windowMs (${windowMs} ms) (docs/claude/ios-screens.md, Instant profiles)`, window * 1000 >= windowMs);
    });

    test('the lobby return waits the web\'s seq-gate gap for gameEnd', () => {
        const wait = swiftNumber('iOSClient/BABOnline/State/LobbyReturn.swift', 'gameEndWait');
        const gap = jsNumber('client/src/state/SeqGate.js', 'GAP_TIMEOUT_MS');
        inStep(`LobbyReturn.swift gameEndWait (${wait} s) must equal client/src/state/SeqGate.js GAP_TIMEOUT_MS (${gap} ms) (docs/claude/ios-lobbies.md, Play again)`, wait * 1000 === gap);
    });

    test('the badge toast stays up as long as the web\'s', () => {
        const secs = swiftNumber('iOSClient/BABOnline/State/BadgeAwards.swift', 'visibleSeconds');
        const ms = jsNumber('client/src/main.js', 'BADGE_TOAST_MS');
        inStep(`BadgeAwards.swift visibleSeconds (${secs} s) must equal client/src/main.js BADGE_TOAST_MS (${ms} ms) (docs/claude/ios-screens.md, Badges)`, secs * 1000 === ms);
    });

    test('the password rule\'s lengths match the server\'s', () => {
        const { PASSWORD_MIN_LENGTH, PASSWORD_MAX_LENGTH } = require('../../admin/setPassword');
        const min = swiftNumber('iOSClient/BABOnline/State/AccountRules.swift', 'minLength');
        const max = swiftNumber('iOSClient/BABOnline/State/AccountRules.swift', 'maxLength');
        expect({ rule: 'AccountRules.swift PasswordRule minLength / maxLength must equal server/admin/setPassword.js PASSWORD_MIN_LENGTH / PASSWORD_MAX_LENGTH (docs/claude/ios-screens.md, Account: Change Password, password rule, reset notice)', min, max })
            .toEqual({ rule: expect.any(String), min: PASSWORD_MIN_LENGTH, max: PASSWORD_MAX_LENGTH });
    });
});
