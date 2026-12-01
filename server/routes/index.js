/**
 * Express routes
 */

const express = require('express');
const { getDB } = require('../database');
const { healthHandler } = require('./health');
const { logger } = require('../utils/logger');
const router = express.Router();

// Deploy measurement (docs/claude/server-infra.md, Deploys): the first 200
// from /ready is when Railway's healthcheck can pass and switch traffic to
// this instance; logged once per process
let readyLogged = false;

// The main page (`/`, the built client/dist/index.html) is served by
// server/staticAssets.js, mounted before these routes

// Privacy policy
router.get('/privacy', (req, res) => {
    res.send(`<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>BAB Online - Privacy Policy</title>
    <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 700px; margin: 40px auto; padding: 0 20px; color: #e0e0e0; background: #1a1a1a; line-height: 1.6; }
        h1 { color: #4dcc73; }
        h2 { color: #ccc; margin-top: 2em; }
        p { margin: 0.8em 0; }
        a { color: #4dcc73; }
        ul { margin: 0.8em 0; }
        li { margin: 0.4em 0; }
    </style>
</head>
<body>
    <h1>BAB Online — Privacy Policy</h1>
    <p><strong>Last updated:</strong> December 1, 2026</p>

    <p>BAB Online collects only what the game needs to run. There are no ads, no tracking, no analytics, and we never sell your data.</p>

    <h2>What We Collect</h2>
    <ul>
        <li><strong>Account:</strong> your username and your password, stored only as a bcrypt hash. We don't ask for your real name, email address, or phone number.</li>
        <li><strong>Sign-in sessions:</strong> for each device that stays signed in (up to 5), a hashed sign-in token and when it was created and last used. A session stops working 90 days after its last use. The token itself is kept on your device (the iOS Keychain, encrypted with an Android Keystore key on Android, or your browser's storage). An account that hasn't been used since November 7, 2026 may still hold one older sign-in token stored as is, without the 90-day limit; it is replaced with a hashed one the next time it is used.</li>
        <li><strong>Profile:</strong> the stock picture you chose, or a picture you uploaded. Other players only ever see a copy we re-encode with its metadata (such as photo location) removed, and new uploads are normally stored that way too. A picture uploaded before November 8, 2026 may still be stored as it was uploaded, metadata included, until you replace it or delete your account.</li>
        <li><strong>Games:</strong> your statistics (wins, losses, points, bids and tricks) and a record of each finished game: the usernames of the people who played, the bots' names, the scores, each seat's statistics for that game, how many times each seat used /help (and whether that made it a bot-assisted game for that player), and when it ended.</li>
        <li><strong>Games in progress:</strong> while a game or tournament is running, its state is saved to our database so it can continue after a server update: who is in each seat, each player's cards, bids, tricks and scores, how many times each player has used /help, the game log, and its chat (including spectators' messages), and for a game started from a lobby, the lobby's name and the usernames of its members (including members who sat out and watched); for a tournament, from when it is created, also its name, players, scoreboard and chat. It is normally deleted when the game ends, or about 10 minutes after a tournament ends (while its final standings are shown), and always within a day.</li>
        <li><strong>Tournaments:</strong> a record of each finished tournament: its name, its host's username, the usernames of the players who finished it, the final standings (each player's score in every round and in total, including players who left before the end), the winners, the cut for a buck result if one was played (who took part, how many rounds it took, and who won), and when it started and ended.</li>
        <li><strong>Safety:</strong> the players you block, reports you file (who you reported, the reason you wrote, where it happened, and when), and reports other players file about you.</li>
        <li><strong>Admin records:</strong> when an admin acts on an account or a report (for example a rename, a password reset link, or a deletion), a log entry with the admin's username, the account's username, the action, its result, a short note, and the time. A signed-in player who tries to use an admin function is logged the same way, with their username. Password reset links are stored only as a hash.</li>
        <li><strong>Server logs:</strong> the server logs events such as sign-ins, sign-ups, wrong passwords, blocks and unblocks (who blocked whom), reports (who reported whom, not the reason), and errors, with the usernames involved. A sign-in with your password also logs your IP address, and so does a sign-in, account deletion, or sign-up that is refused after too many attempts. Railway, our host, also records the IP address of every connection to our site in its own request logs. We use these logs to fix problems and to stop password guessing and spam sign-ups. When the app hits an error it may send us a short technical report (the error message and where it happened), logged with your username if you are signed in. Reports are meant for code only: before a report is logged we remove email addresses, IP addresses, long numbers, the query part of links, and quoted text other than code names.</li>
    </ul>
    <p>We don't collect your location, contacts, photo library, or device identifiers. The app contains no analytics or advertising code, and our website sets no cookies.</p>

    <h2>Chat and Voice</h2>
    <p><strong>Text chat</strong> is filtered for profanity and shown to the other players in the room. It is never written to our application's logs. The server keeps the last 50 main room messages and each game lobby's chat in memory only. A game's or tournament's chat is saved to our database with the rest of the game while it is in progress (see "Games in progress" above), so it can continue after a server update, and is deleted with it.</p>
    <p><strong>Voice chat</strong> is optional and needs your permission to use the microphone; we never record it. At a table or in a game lobby, audio is encrypted and goes directly, over WebRTC, between the devices of the people in a game's voice chat (players and, in casual games, spectators); our server only passes along the messages that set up the call. To set up the call your device contacts a STUN server (Cloudflare's, or Google's public ones), which sees your IP address. When a direct connection isn't possible, the encrypted audio is relayed through Cloudflare, which sees the IP addresses involved but cannot listen to the audio. As in any peer-to-peer call, the people in that voice chat can see your IP address. In casual games, people watching can listen and, if allowed, talk.</p>
    <p><strong>Voice in a tournament's lobby</strong> either works the same way, directly between the devices of the people in that lobby, or goes through Cloudflare's servers, which receive it from you and pass it on to the others there. When it goes through Cloudflare's servers, it is encrypted on the way to and from Cloudflare but not end to end, so Cloudflare could technically access it. The other people there do not see your IP address through it, but Cloudflare does. We never record it either way. At a tournament's tables, voice works as at any other table, as described above.</p>

    <h2>Who Can See Your Data</h2>
    <p>Your username, profile picture, and statistics are public: they appear on the leaderboard, in player search and profiles, and at the table, and anyone can see them, even without an account. So do game records (who played, the scores, and when) on the Records page, and tournament records (the tournament's name and date, how many players finished it, the winners, where the player placed, and who won cut for a buck) on the profiles of the players who finished them; Cut for a buck wins also count toward a title on the Records page. Reports, block lists, sessions, and logs are never shown to other players; admins can see reports and the admin log.</p>

    <h2>How We Use Your Data</h2>
    <p>Only to run the game: showing your name and picture to other players, keeping leaderboards and records, reconnecting you to games in progress, including after a server update, handling reports and blocks, and protecting accounts from abuse. We don't use it for advertising or profiling.</p>

    <h2>Where It's Stored and Who Processes It</h2>
    <ul>
        <li><strong>Railway</strong> hosts our server, its logs, and our MongoDB database, in the United States.</li>
        <li><strong>Cloudflare</strong> provides the voice relay and its STUN server, and voice in a tournament's lobby may go through its servers (see Chat and Voice).</li>
        <li><strong>Google</strong> runs the public STUN servers the app uses for voice when Cloudflare's relay is unavailable; they see your IP address only. Google also distributes the Android app through Google Play. If you agreed on your device to share usage and diagnostics, Google Play may share anonymous crash reports and usage statistics with us.</li>
        <li><strong>Apple</strong> distributes the iOS app. If you agreed on your device to share analytics with app developers, Apple may share anonymous crash reports and usage statistics with us.</li>
    </ul>
    <p>We don't sell, rent, or share your data with anyone else, unless the law requires it.</p>

    <h2>How Long We Keep It</h2>
    <ul>
        <li><strong>Account, profile, statistics, and block list:</strong> until you delete your account.</li>
        <li><strong>Sign-in sessions:</strong> they stop working 90 days after their last use, and are deleted with your account.</li>
        <li><strong>Game records:</strong> kept as the game's history. If you delete your account, your username in them is replaced with "[deleted]".</li>
        <li><strong>Tournament records:</strong> kept as the tournament's history. If you delete your account, your username in them is replaced with "[deleted]".</li>
        <li><strong>Reports and the admin log:</strong> kept as a moderation and safety record; they are not deleted automatically.</li>
        <li><strong>Password reset links:</strong> valid for 24 hours and deleted from our database about a week after they expire.</li>
        <li><strong>Old usernames:</strong> if an admin renames your account or merges it into another, the old username stays as a redirect to your account (and stays reserved) until your account is deleted.</li>
        <li><strong>Server logs:</strong> kept by Railway, including its request logs, for a limited time (at most 30 days), then deleted.</li>
        <li><strong>Games in progress:</strong> until the game ends, or about 10 minutes after a tournament ends, and at most one day. Copies in backups expire as described below.</li>
        <li><strong>Backups:</strong> if we keep backups of the database for recovery, deleted data disappears from them as they expire, within 3 months.</li>
    </ul>

    <h2>Data Deletion</h2>
    <p>You can permanently delete your account directly in the app: open <strong>Settings → Delete Account</strong> (iOS and Android) or your <strong>profile page → Delete Account</strong> (web) and confirm with your password. <a href="/delete-account">How to delete your account</a> has the steps, also without the app. This immediately deletes your account, password hash, sign-in sessions, statistics, profile picture, and block list, cancels any open password reset link, deletes any old usernames that redirect to your account, replaces your username with "[deleted]" in game records and tournament records, and removes your chat messages from the saved state of any game or tournament still in progress.</p>
    <p>Some records keep your username, and why:</p>
    <ul>
        <li><strong>Reports</strong> you filed or that were filed about you stay, marked as belonging to a deleted account, so the moderation history is not lost.</li>
        <li><strong>The admin log</strong> keeps the usernames recorded at the time, as a record of what admins did and of attempts to use admin functions.</li>
        <li><strong>Your username</strong> itself stays reserved for 30 days after you delete your account, so nobody else can sign up with it right away; then it is released.</li>
        <li><strong>Other players' block lists</strong> keep your username when you delete your account in the app, so deleting an account and signing up again with the same name can't be used to get around a block. When we delete an account for you (for example at your request by email), we remove the username from block lists too.</li>
        <li><strong>A tournament you played in</strong> that is still running or has only just ended (also one you left) keeps your username in its saved state while it runs and for about 10 minutes after it ends, while its final standings are shown, then that copy is deleted. Its tournament record shows "[deleted]" instead of your username.</li>
        <li><strong>A casual game whose lobby you were in</strong> but did not play in (for example, one you sat out and watched) keeps your username in its saved state, as one of the lobby's members, until the game ends, then it is deleted.</li>
        <li><strong>Server logs and backups</strong> expire on the schedule above.</li>
    </ul>
    <p>You may also email <a href="mailto:support@zalberico.com">support@zalberico.com</a> if you prefer; we will process the request within 48 hours.</p>

    <h2>Children's Privacy</h2>
    <p>BAB Online does not knowingly collect data from children under 13. The game contains no advertising, in-app purchases, or tracking. If you believe a child under 13 has created an account, email us and we will delete it.</p>

    <h2>Changes</h2>
    <p>If we update this policy, the changes will be posted on this page with an updated date.</p>

    <h2>Contact</h2>
    <p>Email: <a href="mailto:support@zalberico.com">support@zalberico.com</a></p>
    <p>Bug reports &amp; feature requests: <a href="https://github.com/dannytakahashi/bab-online/issues">github.com/dannytakahashi/bab-online/issues</a> (issues there are public, so please don't post personal information)</p>
    <p>See our <a href="/support">Support Page</a> for FAQs and more information.</p>
</body>
</html>`);
});

// Support page
router.get('/support', (req, res) => {
    res.send(`<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>BAB Online - Support</title>
    <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 700px; margin: 40px auto; padding: 0 20px; color: #e0e0e0; background: #1a1a1a; line-height: 1.6; }
        h1 { color: #4dcc73; }
        h2 { color: #ccc; margin-top: 2em; }
        h3 { color: #aaa; margin-top: 1.5em; }
        p { margin: 0.8em 0; }
        a { color: #4dcc73; }
        details { margin: 0.8em 0; }
        summary { cursor: pointer; font-weight: bold; color: #ccc; padding: 0.4em 0; }
        summary:hover { color: #4dcc73; }
        details p { margin-left: 1em; }
    </style>
</head>
<body>
    <h1>BAB Online — Support</h1>

    <h2>About</h2>
    <p>BAB Online is a 4-player online multiplayer trick-taking card game (Back Alley Bridge). Play with friends or bots, bid on tricks, and compete for the highest score across 13 hands. Free to play with no ads or in-app purchases.</p>

    <h2>Contact Us</h2>
    <p>Email: <a href="mailto:support@zalberico.com">support@zalberico.com</a></p>
    <p>Bug reports &amp; feature requests: <a href="https://github.com/dannytakahashi/bab-online/issues">github.com/dannytakahashi/bab-online/issues</a></p>

    <h2>Frequently Asked Questions</h2>

    <details>
        <summary>How do I play?</summary>
        <p>BAB Online is a trick-taking card game for 4 players in two teams. Each hand, you bid how many tricks you think you can win, then play your cards. You earn points for meeting your bid and lose points for missing it. The game progresses through 13 hands of varying sizes, and the team with the most points at the end wins.</p>
    </details>

    <details>
        <summary>How do I delete my account?</summary>
        <p>You can delete your account directly in the app. On iOS and Android, open <strong>Settings</strong> (the gear icon in the main room) and tap <strong>Delete Account</strong>; on the web, open your <strong>profile page</strong> and click <strong>Delete Account</strong>. You'll confirm with your password, and your account, statistics, profile picture, and block list are deleted immediately, and your username is replaced with "[deleted]" in game records and tournament records. Reports, the admin log, and other players' block lists keep your username, and so do a tournament still running or only just ended that you played in (in its saved standings, until about 10 minutes after it ends) and a casual game whose lobby you were in but did not play in (until it ends); your chat messages are removed from the saved state of any game or tournament still in progress. The <a href="/privacy">Privacy Policy</a> explains why. (When we delete an account for you by email, block lists drop the username too.)</p>
        <p>You may also email <a href="mailto:support@zalberico.com">support@zalberico.com</a> with your username and we will delete your account within 48 hours.</p>
    </details>

    <details>
        <summary>I'm having connection issues</summary>
        <p>If you're experiencing disconnections or trouble joining games:</p>
        <p>1. Check your internet connection and try switching between Wi-Fi and cellular data.</p>
        <p>2. Close and reopen the app — it will automatically reconnect and rejoin any in-progress game.</p>
        <p>3. If you were in a game, you have 60 seconds to reconnect before other players can replace you with a bot.</p>
        <p>If problems persist, please contact us at <a href="mailto:support@zalberico.com">support@zalberico.com</a>.</p>
    </details>

    <details>
        <summary>What data do you collect?</summary>
        <p>Your username, a hashed password, your profile picture, your game statistics and game records, the record of each tournament you finished (its final standings, winners and cut for a buck result, shown on your profile), the players you block, and any reports you file. Our server logs record your IP address when you sign in with your password, and our host, Railway, logs the IP address of each connection. While a game or tournament is in progress, its state and chat are saved so it can continue after a server update, and deleted when it ends (about 10 minutes after, for a tournament's final standings; within a day at most). Main room and game lobby chat is not saved (a tournament's chat is, from when it is created), and voice chat goes directly between the people in a game's voice chat and is never recorded (when needed, Cloudflare relays the encrypted audio and cannot listen to it). Voice in a tournament's lobby may instead go through Cloudflare's servers, which could technically access it and which see your IP address; we never record that either. We do not collect your real name, email address, location, or device identifiers, and there are no ads or tracking. See our <a href="/privacy">Privacy Policy</a> for full details.</p>
    </details>

    <details>
        <summary>Can I get a hint during a game?</summary>
        <p>Yes. On your turn, type <strong>/help</strong> in the game chat (in the iOS app, type <strong>?help</strong>; newer versions also accept /help) and you'll see the bid or card our strongest bot would choose in your seat, with a short reason. Only you see the suggestion; the table sees a line saying that you asked. Asking again on the same turn is free, and so is a move where you have only one legal card. Each game you get 3 free uses; if you use /help a 4th time, that game counts as bot-assisted for you: if you win, it goes in your bot-game statistics instead of your human ones and is listed with the bot games in Records; a loss or a tie stays in your human statistics. This works in tournament games too.</p>
    </details>

    <details>
        <summary>Can I play with fewer than 4 people?</summary>
        <p>Yes! You can fill empty seats with bot players. There are 5 bot personalities with different play styles. You can also play solo with 3 bots.</p>
    </details>

    <h2>Links</h2>
    <p><a href="/privacy">Privacy Policy</a></p>
    <p><a href="/delete-account">Delete your account</a></p>
</body>
</html>`);
});

// Terms of Use — includes the zero-tolerance UGC policy required by App Store Guideline 1.2
router.get('/terms', (req, res) => {
    res.send(`<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>BAB Online - Terms of Use</title>
    <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 700px; margin: 40px auto; padding: 0 20px; color: #e0e0e0; background: #1a1a1a; line-height: 1.6; }
        h1 { color: #4dcc73; }
        h2 { color: #ccc; margin-top: 2em; }
        p { margin: 0.8em 0; }
        a { color: #4dcc73; }
        ul { margin: 0.8em 0; }
    </style>
</head>
<body>
    <h1>BAB Online — Terms of Use</h1>
    <p><strong>Last updated:</strong> December 1, 2026</p>

    <h2>Acceptance</h2>
    <p>By creating an account or playing BAB Online you agree to these terms. If you do not agree, do not use the service.</p>

    <h2>User Conduct — Zero Tolerance for Objectionable Content</h2>
    <p>BAB Online includes text chat and voice chat with other players. There is <strong>no tolerance for objectionable content or abusive behavior</strong>, including but not limited to:</p>
    <ul>
        <li>Harassment, threats, or hate speech</li>
        <li>Obscene, sexual, or violent content</li>
        <li>Offensive usernames, lobby names, or profile pictures</li>
        <li>Spam or impersonation</li>
    </ul>
    <p>Violations may result in immediate account termination without notice.</p>

    <h2>Moderation Tools</h2>
    <p>You can <strong>report</strong> any player and <strong>block</strong> any player from within the app (block hides their chat messages from you immediately). Reports are reviewed within 24 hours, and offending users may be removed.</p>

    <h2>Accounts</h2>
    <p>You are responsible for your account. You may delete your account at any time in the app (Settings → Delete Account on iOS and Android, profile page on web, or see <a href="/delete-account">how to delete your account</a>); see the <a href="/privacy">Privacy Policy</a> for what deletion removes.</p>

    <h2>Service</h2>
    <p>BAB Online is provided free of charge, as-is, with no warranty. We may modify or discontinue the service at any time.</p>

    <h2>Contact</h2>
    <p>Email: <a href="mailto:support@zalberico.com">support@zalberico.com</a></p>
</body>
</html>`);
});

// How to delete an account, without the app and without signing in: Google
// Play's account deletion URL. What is kept must match /privacy (Data Deletion)
router.get('/delete-account', (req, res) => {
    res.send(`<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>BAB Online - Delete Your Account</title>
    <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 700px; margin: 40px auto; padding: 0 20px; color: #e0e0e0; background: #1a1a1a; line-height: 1.6; }
        h1 { color: #4dcc73; }
        h2 { color: #ccc; margin-top: 2em; }
        p { margin: 0.8em 0; }
        a { color: #4dcc73; }
        ul { margin: 0.8em 0; }
        li { margin: 0.4em 0; }
    </style>
</head>
<body>
    <h1>Delete your BAB Online account</h1>
    <p>You can delete your BAB Online account and its data at any time. You don't need the app for it.</p>

    <h2>How to delete it</h2>
    <ul>
        <li><strong>On the website:</strong> sign in at <a href="/">babonline.io</a>, open your <strong>profile page</strong> (your name in the main room), click <strong>Delete Account</strong> and confirm with your password.</li>
        <li><strong>In the Android or iOS app:</strong> open <strong>Settings</strong> (the gear icon in the main room), tap <strong>Delete Account</strong> and confirm with your password.</li>
        <li><strong>By email:</strong> if you can't sign in, write to <a href="mailto:support@zalberico.com?subject=Delete%20my%20BAB%20Online%20account">support@zalberico.com</a> with your username. We delete the account within 48 hours, after checking that it is yours.</li>
    </ul>

    <h2>What is deleted</h2>
    <p>Right away, for good: your account, password hash, sign-in sessions, statistics, profile picture and block list, and any old usernames that redirect to your account. Your username is replaced with "[deleted]" in game records and tournament records, and your chat messages are removed from the saved state of any game or tournament still in progress.</p>

    <h2>What is kept, and for how long</h2>
    <ul>
        <li><strong>Your username</strong> stays reserved for 30 days, so nobody else can sign up with it right away; then it is released.</li>
        <li><strong>Reports</strong> you filed or that were filed about you, and the <strong>admin log</strong>, stay as a moderation and safety record; they are not deleted automatically.</li>
        <li><strong>Other players' block lists</strong> keep your username when you delete your account yourself. When we delete it for you (by email), it is removed from them too.</li>
        <li><strong>A tournament you played in</strong> that is still running or has only just ended keeps your username in its saved state until about 10 minutes after it ends, and <strong>a casual game whose lobby you were in</strong> but did not play in, until it ends.</li>
        <li><strong>Server logs</strong> are kept for at most 30 days, and <strong>backups</strong>, if we keep any, expire within 3 months.</li>
    </ul>
    <p>The <a href="/privacy">Privacy Policy</a> has the details. Questions: <a href="/support">Support</a> or <a href="mailto:support@zalberico.com">support@zalberico.com</a>.</p>
</body>
</html>`);
});

// Apple App Site Association — links iOS app with this domain for password autofill
router.get('/.well-known/apple-app-site-association', (req, res) => {
    res.set('Content-Type', 'application/json');
    res.json({
        webcredentials: {
            apps: ['9SYNY7K2HE.com.bab-online.BABOnline']
        }
    });
});

// Digital Asset Links — the Android app and this site share saved passwords (no
// App Links). The fingerprint is Google Play's app signing key (Play Console, App
// signing), which signs what people install; the upload key never reaches a phone.
// A different key here breaks the sharing: it must be served as JSON, 200, no redirect
router.get('/.well-known/assetlinks.json', (req, res) => {
    const relation = ['delegate_permission/common.get_login_creds'];
    res.set('Content-Type', 'application/json');
    res.json([
        { relation, target: { namespace: 'web', site: 'https://babonline.io' } },
        {
            relation,
            target: {
                namespace: 'android_app',
                package_name: 'com.babonline.android',
                sha256_cert_fingerprints: [
                    '92:F1:C7:91:B5:82:57:F8:B6:35:98:76:87:B0:1B:87:B0:9E:28:7A:EA:7D:41:8F:C4:B1:53:D0:17:D9:C6:B9'
                ]
            }
        }
    ]);
});

// Health check endpoint - is the server running? Always 200, plus the DB
// state and live counts (routes/health.js)
router.get('/health', healthHandler);

/**
 * Deploy survival (LIVE_PERSIST=on, persist/liveStore.js ready()): false
 * while the store's boot sweep (adopting the tables the old instance
 * released) has not finished its first pass, at most 20 s after it
 * started; true otherwise (off, write, 'on' without the unique index) and
 * if the store cannot be read.
 */
function liveGamesReady() {
    try {
        return require('../game/persist/liveStore').getLiveStore().ready() !== false;
    } catch {
        return true;
    }
}

// Readiness check - is the server ready to accept traffic? 200 once connectDB
// has connected and Mongo answers a ping: the Railway deploy healthcheck
// (.railway/railway.ts). With LIVE_PERSIST=on, also once the boot sweep is
// done (503 {checks: {database: 'ok', liveGames: 'sweeping'}} until then,
// 20 s at most), so the new deploy takes traffic with the released tables
// already adopted; it never waits on a table another live instance holds
router.get('/ready', async (req, res) => {
    try {
        // Check database connection
        const db = getDB();
        if (!db) {
            throw new Error('Database not connected');
        }

        await db.admin().ping();

        if (!liveGamesReady()) {
            res.status(503).json({
                status: 'not ready',
                checks: {
                    database: 'ok',
                    liveGames: 'sweeping'
                }
            });
            return;
        }

        if (!readyLogged) {
            readyLogged = true;
            logger.info('Ready: first 200', { at: new Date().toISOString() });
        }
        res.json({
            status: 'ready',
            checks: {
                database: 'ok'
            }
        });
    } catch (error) {
        res.status(503).json({
            status: 'not ready',
            checks: {
                database: 'failed'
            },
            error: error.message
        });
    }
});

// Liveness check - is the server alive and not deadlocked?
router.get('/live', (req, res) => {
    res.json({ status: 'alive' });
});

module.exports = router;
