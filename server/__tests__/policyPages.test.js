/**
 * /privacy and /support (server/routes/index.js): the App Store privacy
 * policy URL and the support URL. The policy must keep naming its date and
 * the outside services that see player data, and say what an account
 * deletion keeps; a change to what the server stores or who processes it
 * should fail here until the policy says so too (and the date moves).
 */

const http = require('http');
const express = require('express');

const routes = require('../routes');

let server;
let base;

beforeAll(async () => {
    const app = express();
    app.use('/', routes);
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    base = `http://127.0.0.1:${server.address().port}`;
});

afterAll(async () => {
    await new Promise((resolve) => server.close(resolve));
});

async function page(path) {
    const res = await fetch(base + path);
    expect(res.status).toBe(200);
    return res.text();
}

describe('/privacy', () => {
    let html;
    beforeAll(async () => { html = await page('/privacy'); });

    test('shows the effective date', () => {
        expect(html).toContain('<strong>Last updated:</strong> December 31, 2026');
    });

    test('says the /help counts are kept with the game and in its record (server/socket/assistHandlers.js, buildGameEndRecord)', () => {
        expect(html).toContain('how many times each seat used /help (and whether that made it a bot-assisted game for that player)');
        expect(html).toContain('how many times each player has used /help, the game log, and its chat');
    });

    test('names every processor that sees player data', () => {
        // Railway: server, logs, database; Cloudflare: TURN relay + STUN
        // (server/voice/turnCredentials.js); Google: the STUN fallback
        expect(html).toMatch(/<strong>Railway<\/strong> hosts our server, its logs, and our MongoDB database/);
        expect(html).toMatch(/<strong>Cloudflare<\/strong> provides the voice relay/);
        expect(html).toMatch(/<strong>Google<\/strong> runs the public STUN servers/);
    });

    test('says what deletion keeps (server/admin/accountDelete.js)', () => {
        expect(html).toContain('"[deleted]"');
        expect(html).toMatch(/<strong>Reports<\/strong> you filed or that were filed about you stay/);
        expect(html).toMatch(/<strong>The admin log<\/strong> keeps the usernames/);
        // the deleted name's 30-day hold (accountDelete.NAME_HOLD_MS)
        expect(html).toMatch(/<strong>Your username<\/strong> itself stays reserved for 30 days after you delete your account/);
        expect(html).toMatch(/<strong>Other players' block lists<\/strong> keep your username when you delete your account in the app/);
        // an admin delete (an email request) pulls the name (pullBlocks default)
        expect(html).toContain('we remove the username from block lists too');
    });

    test('mentions the sign-in IP log and chat staying out of the logs', () => {
        expect(html).toContain('A sign-in with your password also logs your IP address');
        // Railway's edge logs every connection's IP (its HTTP logs)
        expect(html).toContain('Railway, our host, also records the IP address of every connection');
        // safetyHandlers logs blocks and who reported whom, never the reason
        expect(html).toContain('reports (who reported whom, not the reason)');
        // Narrowed for deploy survival (owner, 2026-11-17): the database's own
        // slow-operation log may record a saved game update, chat included
        expect(html).toContain('It is never written to our application\'s logs.');
        expect(html).not.toContain('It is never written to our logs.');
        // Deploy survival (LIVE_PERSIST, server-infra.md Live game persistence):
        // a game's and a tournament's chat is in its live document
        expect(html).toContain('A game\'s or tournament\'s chat is saved to our database with the rest of the game while it is in progress (see "Games in progress" above), so it can continue after a server update, and is deleted with it.');
        expect(html).not.toContain('never saved to our database');
        // client error reports (server/socket/clientErrorHandlers.js)
        expect(html).toContain('When the app hits an error it may send us a short technical report (the error message and where it happened), logged with your username if you are signed in. Reports are meant for code only: before a report is logged we remove email addresses, IP addresses, long numbers, the query part of links, and quoted text other than code names.');
    });

    test('says who is in a voice chat: players and, in casual games, spectators (server/voice/gameVoice.js)', () => {
        expect(html).toContain('between the devices of the people in a game\'s voice chat (players and, in casual games, spectators)');
        expect(html).toContain('the people in that voice chat can see your IP address');
        expect(html).toContain('In casual games, people watching can listen and, if allowed, talk.');
        expect(html).not.toContain('the players you talk with can see your IP address');
    });

    test('says what Same room compares and keeps: addresses in memory only, never shown or logged (server/voice/sameRoom.js)', () => {
        expect(html).toContain('People in one physical room can mark each other as in the same room');
        expect(html).toContain('The server compares the addresses in memory only: it never shows them to anyone and never writes them to its logs.');
        expect(html).toContain('Who is marked is kept in memory only, never in our database; our logs note a mark by username, without any address.');
    });

    test('says how a tournament\'s voice travels, in its lobby and at its tables, true with VOICE_SFU off, on or fallen back (server/voice/sfu/, tableVoice.js)', () => {
        // Direct at casual tables and in game lobbies, in every mode
        expect(html).toContain('we never record it. At a casual table or in a game lobby, audio is encrypted and goes directly, over WebRTC, between the devices');
        expect(html).toContain('the encrypted audio is relayed through Cloudflare, which sees the IP addresses involved but cannot listen to the audio.');
        // A tournament: the mesh, or the Cloudflare SFU
        expect(html).toContain('<strong>Voice in a tournament</strong>, in its lobby and at its tables, either works the same way, directly between the devices of the people in that voice chat, or goes through Cloudflare\'s servers, which receive it from you and pass it on to the others there.');
        expect(html).toContain('it is encrypted on the way to and from Cloudflare but not end to end, so Cloudflare could technically access it.');
        expect(html).toContain('The other people there do not see your IP address through it, but Cloudflare does. We never record it either way.');
        // a table's voice may still be relayed (TURN), so never "always direct"
        expect(html).not.toContain('voice works as at any other table');
        expect(html).toContain('People in the tournament who are watching one of its tables can listen and talk there.');
        expect(html).not.toContain('always direct');
        expect(html).toContain('<strong>Cloudflare</strong> provides the voice relay and its STUN server, and voice in a tournament, in its lobby and at its tables, may go through its servers (see Chat and Voice).');
    });

    test('says what a game in progress keeps, and for how long (deploy survival: liveGames / liveTournaments)', () => {
        // What We Collect
        expect(html).toContain('<li><strong>Games in progress:</strong> while a game or tournament is running, its state is saved to our database so it can continue after a server update: who is in each seat, each player\'s cards, bids, tricks and scores, how many times each player has used /help, the game log, and its chat (including spectators\' messages), and for a game started from a lobby, the lobby\'s name and the usernames of its members (including members who sat out and watched); for a tournament, from when it is created, also its name, players, scoreboard and chat. It is normally deleted when the game ends, or about 10 minutes after a tournament ends (up to about 2 hours while players stay to look at its final standings), and always within a day.</li>');
        // How Long We Keep It (the TTL: expireAt = createdAt + 24 h)
        expect(html).toContain('<li><strong>Games in progress:</strong> until the game ends, or about 10 minutes after a tournament ends (up to about 2 hours while players stay to look at the results), and at most one day. Copies in backups expire as described below.</li>');
        expect(html).toContain('reconnecting you to games in progress, including after a server update');
        // Deletion: the chat scrub, and a tournament's standings (a member who
        // left a running one can delete their account: their scoreboard row
        // stays until the tournament is deleted). "saved
        // state": the scrub runs only with LIVE_PERSIST write/on (liveStore.scrubChat),
        // so off (nothing saved) keeps today's in-memory chat as it was
        expect(html).toContain('replaces your username with "[deleted]" in game records and tournament records, and removes your chat messages from the saved state of any game or tournament still in progress.');
        expect(html).not.toContain('A tournament that has just finished');
        // the live copy goes ~10 minutes after the end; the record stays as
        // history with "[deleted]" (profileHandlers.recordTournament's
        // renamer, accountDelete's tournamentRecords step)
        expect(html).toContain('<strong>A tournament you played in</strong> that is still running or has only just ended (also one you left) keeps your username in its saved state while it runs and for about 10 minutes after it ends (up to about 2 hours while players stay to look at its final standings), then that copy is deleted. Its tournament record shows "[deleted]" instead of your username.');
        expect(html).not.toContain('for about 10 minutes after it ends, then it is deleted.');
        // A lobby member who sat out a casual game (an 'extra', watching) can
        // delete their account mid-game (findLiveActivity: entrants, players,
        // seat owners only); gameCodec saves lobbyOrigin (order, casualUsers,
        // extras, ...) and casualVoice.lobbyExtras by username, which the
        // chat scrub leaves
        expect(html).toContain('<strong>A casual game whose lobby you were in</strong> but did not play in (for example, one you sat out and watched) keeps your username in its saved state, as one of the lobby\'s members, until the game ends, then it is deleted.');
    });

    test('says what the tournament history keeps, who sees it, and that a deletion makes it "[deleted]" (tournamentRecords, 2026-11-25)', () => {
        expect(html).toContain('<li><strong>Tournaments:</strong> a record of each finished tournament: its name, its host\'s username, the usernames of the players who finished it, the final standings (each player\'s score in every round and in total, including players who left before the end), the winners, the cut for a buck result if one was played (who took part, how many rounds it took, and who won), and when it started and ended.</li>');
        expect(html).toContain('tournament records (the tournament\'s name and date, how many players finished it, the winners, where the player placed, and who won cut for a buck) on the profiles of the players who finished them; Cut for a buck wins also count toward a title on the Records page.');
        expect(html).toContain('<li><strong>Tournament records:</strong> kept as the tournament\'s history. If you delete your account, your username in them is replaced with "[deleted]".</li>');
    });

    test('says what game notifications store, who delivers them and that turning off or deleting removes it (server/push/devices.js)', () => {
        expect(html).toContain('<li><strong>Game notifications:</strong> if you turn on game notifications in the app\'s settings, we store that device\'s push address (sent through Apple or Google), with your username, the app\'s version and the type of device, to tell you when someone starts a game. Turning it off or deleting your account removes it.</li>');
        expect(html).toContain('or device identifiers (other than the push address of a device where you turn on game notifications or add our widget).');
        expect(html).toContain('<strong>Apple</strong> and <strong>Google</strong> deliver game notifications, if you turn them on');
        expect(html).toContain('<li><strong>Game notification push addresses:</strong> until you turn game notifications off on that device or delete your account');
        // accountDelete.eraseAccount deletes the pushDevices rows
        expect(html).toContain('profile picture, block list, and push addresses (for game notifications and widgets), cancels');
    });

    test('says what the widget sends and stores, for how long, and what Apple gets (server/routes/widget.js, push/widgetDevices.js, push/widgetPush.js)', () => {
        const days = require('../push/widgetDevices').TTL_SEC / 86400;
        expect(html).toContain('<li><strong>Widget:</strong> if you add our widget on an iPhone, iPad or Mac, it uses that device\'s sign-in token to ask our server for the open lobbies and games in progress.');
        expect(html).toContain('we also store a push address for it, with your username and the type of device.');
        expect(html).toContain(`It is deleted when you delete your account, or about ${days} days after the widget last asked`);
        expect(html).toContain(`<li><strong>Widget push addresses:</strong> until about ${days} days after the widget last asked for the list of games`);
        // the nudge carries no name and no text (apns.js payload, kind 'widgets')
        expect(html).toContain('it receives the widget\'s push address and no text or names.');
        expect(require('../push/apns').payload({ kind: 'widgets' })).toEqual({ aps: { 'content-changed': true } });
    });

    test('keeps the contact address and the in-app deletion path', () => {
        expect(html).toContain('mailto:support@zalberico.com');
        expect(html).toContain('<strong>Settings → Delete Account</strong> (iOS and Android)');
        expect(html).toContain('<a href="/delete-account">');
    });

    test('covers the Android app: the saved sign-in token and Google Play', () => {
        expect(html).toContain('encrypted with an Android Keystore key on Android');
        expect(html).toContain('Google also distributes the Android app through Google Play.');
    });

    test('no longer claims nothing reaches a third party', () => {
        expect(html).not.toMatch(/do not sell, share, or transfer your data to any third parties/);
        expect(html).not.toMatch(/Your data stays on our server/);
    });
});

describe('/support', () => {
    test('the data answers match the policy', async () => {
        const html = await page('/support');
        expect(html).toContain('Our server logs record your IP address when you sign in with your password, and our host, Railway, logs the IP address of each connection.');
        expect(html).toContain('your username is replaced with "[deleted]" in game records and tournament records.');
        expect(html).toContain('the record of each tournament you finished (its final standings, winners and cut for a buck result, shown on your profile)');
        expect(html).toContain('Reports, the admin log, and other players\' block lists keep your username, and so do a tournament still running or only just ended that you played in (in its saved standings, until about 10 minutes after it ends, or up to about 2 hours while players stay to look at the results) and a casual game whose lobby you were in but did not play in (until it ends); your chat messages are removed from the saved state of any game or tournament still in progress. The <a href="/privacy">Privacy Policy</a> explains why.');
        expect(html).not.toMatch(/We only collect your username, a hashed password, and game statistics/);
        // Harmonized with the policy's "Games in progress"
        expect(html).toContain('While a game or tournament is in progress, its state and chat are saved so it can continue after a server update, and deleted when it ends (about 10 minutes after, or up to about 2 hours while players stay to look at the results, for a tournament\'s final standings; within a day at most). Main room and game lobby chat is not saved (a tournament\'s chat is, from when it is created), and voice chat goes directly');
        // Voice: direct, but a tournament's may use the Cloudflare SFU
        expect(html).toContain('voice chat goes directly between the people in a game\'s voice chat and is never recorded (when needed, Cloudflare relays the encrypted audio and cannot listen to it). Voice in a tournament, in its lobby and at its tables, may instead go through Cloudflare\'s servers, which could technically access it and which see your IP address; we never record that either.');
        // A tournament is saved from creation, its lobby chat included
        expect(html).not.toContain('Main room and lobby chat is not saved');
        expect(html).not.toContain('Chat is not saved');
    });

    test('the /help answer (every client past the upgrade gate has the light bulb and sends /help; 3 free uses, the 4th makes it a bot game)', async () => {
        const html = await page('/support');
        expect(html).toContain('<summary>Can I get a hint during a game?</summary>');
        expect(html).toContain('tap the light bulb by your hand, or type <strong>/help</strong> in the game chat');
        // ?help is a compatibility path no supported client sends (assistHandlers.js)
        expect(html).not.toContain('?help');
        expect(html).toContain('Each game you get 3 free uses; if you use /help a 4th time, that game counts as bot-assisted for you');
        // owner 2026-11-21: only a win moves it to the bot-game statistics
        expect(html).toContain('if you win, it goes in your bot-game statistics instead of your human ones and is listed with the bot games in Records; a loss or a tie stays in your human statistics.');
    });

    test('the feature suits use the four-colour deck (tokens.json card.*, as the web, iOS and Android cards)', async () => {
        const html = await page('/support');
        const { card } = require('../../client/tokens/tokens.json').color;
        const ink = { spades: card.black, hearts: card.red, diamonds: card.blue, clubs: card.green };
        const symbol = { spades: '♠︎', hearts: '♥︎', diamonds: '♦︎', clubs: '♣︎' };
        for (const [suit, hex] of Object.entries(ink)) {
            expect(html).toContain(`.suit--${suit} { color: ${hex}; }`);
            expect(html).toContain(`<span class="suit suit--${suit}" aria-hidden="true">${symbol[suit]}</span>`);
        }
        expect(new Set(Object.values(ink)).size).toBe(4);
        // every feature suit names its suit; no two-colour red class is left
        expect(html).not.toContain('suit--red');
        expect(html).not.toContain('<span class="suit" aria-hidden="true">');
    });
});

// Google Play's account deletion URL: read signed out, names the app, says how
// to ask, what is deleted and what is kept for how long (as /privacy does)
describe('/delete-account', () => {
    let html;
    let privacy;
    beforeAll(async () => { html = await page('/delete-account'); privacy = await page('/privacy'); });

    test('names the app and every way to delete, one without the app or a sign-in', () => {
        expect(html).toContain('Delete your BAB Online account');
        expect(html).toContain('In the Android or iOS app:');
        expect(html).toContain('On the website:');
        expect(html).toContain('mailto:support@zalberico.com?subject=');
        expect(html).toContain('within 48 hours');
        expect(privacy).toContain('within 48 hours');
    });

    test('names the Mac app now that it is on the App Store (site.MAC_APP_STORE_LIVE)', async () => {
        expect(html).toContain('<strong>In the Mac app:</strong>');
        const support = await page('/support');
        expect(support).toContain('Free on iPhone, iPad, Mac and Android');
        expect(support).toContain('The Mac app is on the Mac App Store.');
        expect(support).not.toContain('on its way');
    });

    test('keeps the policy\'s periods (accountDelete.NAME_HOLD_MS; logs; backups)', () => {
        const days = require('../admin/accountDelete').NAME_HOLD_MS / 86400000;
        for (const p of [html, privacy]) {
            expect(p).toContain(`stays reserved for ${days} days`);
            expect(p).toMatch(/at most 30 days/);
            expect(p).toMatch(/within 3 months/);
        }
        for (const kept of ['Reports', 'admin log', 'block lists', 'about 10 minutes after it ends']) expect(html).toContain(kept);
    });

    test('lists the push addresses (game notifications and widgets) among what is deleted (accountDelete.eraseAccount)', () => {
        expect(html).toContain('profile picture, block list and push addresses (for game notifications and widgets), and any old usernames');
    });

    test('is linked from the policy, the support page and the terms', async () => {
        for (const path of ['/privacy', '/support', '/terms']) expect(await page(path)).toContain('href="/delete-account"');
    });
});

// Saved passwords shared with the Android app: Google reads this file, and a
// wrong key or package silently turns the sharing off
describe('/.well-known/assetlinks.json', () => {
    test('JSON, no redirect: the site and the Play-signed app, login credentials only', async () => {
        const res = await fetch(base + '/.well-known/assetlinks.json', { redirect: 'manual' });
        expect(res.status).toBe(200);
        expect(res.headers.get('content-type')).toMatch(/^application\/json/);
        const relation = ['delegate_permission/common.get_login_creds'];
        expect(await res.json()).toEqual([
            { relation, target: { namespace: 'web', site: 'https://babonline.io' } },
            {
                relation,
                target: {
                    namespace: 'android_app',
                    package_name: 'com.babonline.android',
                    sha256_cert_fingerprints: ['92:F1:C7:91:B5:82:57:F8:B6:35:98:76:87:B0:1B:87:B0:9E:28:7A:EA:7D:41:8F:C4:B1:53:D0:17:D9:C6:B9']
                }
            }
        ]);
    });
});
