/**
 * The public pages: /support (the App Store and Google Play support URL,
 * and the site's front page for people who want the app rather than the
 * game), /privacy (the privacy policy URL), /terms and /delete-account
 * (Google Play's account deletion URL). The frame, colors and store links
 * are ./site.js.
 *
 * The policy's wording is pinned sentence by sentence in
 * server/__tests__/policyPages.test.js: a change to what the server stores
 * or who processes it must change the policy (and its date) with it.
 */

'use strict';

const express = require('express');
const {
    sitePage, pageHead, plaque, getButtons,
    SUPPORT_EMAIL, ISSUES_URL, MAC_APP_STORE_LIVE,
} = require('./site');

const router = express.Router();

const POLICY_DATE = 'December 31, 2026';

// Support: what the game is, where to get it, help, contact
router.get('/support', (req, res) => {
    res.send(sitePage({
        path: '/support',
        title: 'BAB Online · Back Alley Bridge with friends',
        description: 'Back Alley Bridge, the trick-taking card game for four, online. Play with friends or bots on iPhone, iPad, Android and the web. Free, with no ads.',
        body: `
<section class="felt"><div class="wrap hero">
    <div>
        ${plaque()}
        <h1>Back Alley Bridge for four, wherever you are</h1>
        <p class="lede">Bid the tricks you think you can take, then go take them. Play with friends over voice chat, fill empty seats with bots, or run a tournament. Free, with no ads and no in-app purchases.</p>
        ${getButtons()}
    </div>
    <div class="shots">
        <img class="shots__mac" src="/assets/site/mac-bidding.webp" width="1600" height="998" alt="A game on a computer: the bidding pad open over the green table, with chat at the side.">
        <img class="shots__phone" src="/assets/site/iphone-hand.webp" width="600" height="1305" alt="A game on an iPhone: three cards in the middle of the table and your hand below.">
    </div>
</div></section>

<div class="wrap">
    <nav class="quick" aria-label="Help">
        <a href="#faq"><strong>Questions?</strong>Answers to the common ones below.</a>
        <a href="mailto:${SUPPORT_EMAIL}"><strong>Email us</strong>${SUPPORT_EMAIL}</a>
        <a href="${ISSUES_URL}"><strong>Found a bug?</strong>Report it on GitHub.</a>
    </nav>

    <section class="section" aria-labelledby="features">
        <div class="section-head">
            <h2 id="features">A card table that's always set up</h2>
            <p>Everything you need for a game night, without the shuffling.</p>
        </div>
        <div class="features">
            <article class="feature"><span class="suit suit--spades" aria-hidden="true">♠︎</span>
                <h3>Friends or bots</h3>
                <p>Open a table in the main room and your friends can join. Any empty seat takes a bot: there are five, each with its own style. Or play solo against three of them.</p></article>
            <article class="feature"><span class="suit suit--hearts" aria-hidden="true">♥︎</span>
                <h3>Talk at the table</h3>
                <p>Voice and text chat at the table, so it feels like the kitchen table. Block or report anyone with a tap.</p></article>
            <article class="feature"><span class="suit suit--diamonds" aria-hidden="true">♦︎</span>
                <h3>Tournaments</h3>
                <p>Run a tournament of one to five rounds for the whole group. Partners rotate every round, and the best total score wins.</p></article>
            <article class="feature"><span class="suit suit--clubs" aria-hidden="true">♣︎</span>
                <h3>Learn as you play</h3>
                <p>Your first game starts with a tutorial that walks you through it. Stuck later? Tap the light bulb to see what our best bot would do, and why.</p></article>
            <article class="feature"><span class="suit suit--spades" aria-hidden="true">♠︎</span>
                <h3>Stats, records and badges</h3>
                <p>A leaderboard, the Records page, every game's history hand by hand, and badges you earn at the table.</p></article>
            <article class="feature"><span class="suit suit--hearts" aria-hidden="true">♥︎</span>
                <h3>Free, for real</h3>
                <p>No ads, no in-app purchases and no tracking. An account is just a username and a password.</p></article>
        </div>
    </section>

    <section class="section" aria-labelledby="how">
        <div class="section-head">
            <h2 id="how">How to play</h2>
            <p>A cousin of contract bridge, and a lot quicker to learn.</p>
        </div>
        <ol class="rules">
            <li><h3>Pick partners</h3><p>Four players draw cards. The two highest play together against the other two, sitting across from each other.</p></li>
            <li><h3>Bid</h3><p>Each hand, a card is turned up for trump. Everyone bids how many tricks they'll take, and partners add their bids together.</p></li>
            <li><h3>Play</h3><p>Follow suit if you can. The highest trump takes the trick, and the HI and LO jokers are always the two highest trumps.</p></li>
            <li><h3>Score</h3><p>Make your team's bid and you score ten points a trick bid, plus one for each extra. Miss it and you lose the bid instead.</p></li>
        </ol>
        <p class="fine">A game is 13 hands: 12 cards each, down to 1, and back up to 13. The highest score at the end wins.</p>
    </section>

    <section class="section faq" aria-labelledby="faq">
        <h2 id="faq">Questions and answers</h2>

        <details>
            <summary>Where can I play?</summary>
            <p>On iPhone and iPad from the <a href="https://apps.apple.com/app/id6759510890">App Store</a>, on Android phones and tablets from <a href="https://play.google.com/store/apps/details?id=com.babonline.android">Google Play</a>, and in your browser at <a href="/">babonline.io</a> on any computer or tablet.${MAC_APP_STORE_LIVE ? ' The Mac app is on the Mac App Store.' : ' A Mac app is on its way.'} It's the same account and the same tables everywhere, so friends on different devices can play together.</p>
        </details>

        <details>
            <summary>Can I play with fewer than 4 people?</summary>
            <p>Yes. Fill any empty seat with a bot: there are five bot personalities, each with its own way of bidding and playing. You can also play solo against three bots.</p>
        </details>

        <details>
            <summary>Can I get a hint during a game?</summary>
            <p>Yes. On your turn, tap the light bulb by your hand, or type <strong>/help</strong> in the game chat, and you'll see the bid or card our strongest bot would choose in your seat, with a short reason. Only you see the suggestion; the table sees a line saying that you asked. Asking again on the same turn is free, and so is a move where you have only one legal card. Each game you get 3 free uses; if you use /help a 4th time, that game counts as bot-assisted for you: if you win, it goes in your bot-game statistics instead of your human ones and is listed with the bot games in Records; a loss or a tie stays in your human statistics. This works in tournament games too.</p>
        </details>

        <details>
            <summary>What is the Rating on the leaderboard?</summary>
            <p>It measures how well you bid and play, with the luck taken out. After each game, every bid and card you chose is compared with what Mary, our strongest bot, would have done in your seat, knowing only what you knew. Both choices are played out on many possible deals to see which gives your team the better chance to win. Mary's rating is 1500, so above 1500 means you play better than she does. Your cards, your partner and who won don't count, and neither do moves you made after using /help, with the tutorial on, or that a bot made for you. A rating needs 30 games, with people or bots. The number after ± shows how sure it is: your true rating is very likely within that much of the number shown, and it gets smaller as you play. Games with bots count from December 19, 2026. Get Your Bid games don't count.</p>
        </details>

        <details>
            <summary>How do I join a tournament?</summary>
            <ol>
                <li>Sign in and look in the main room: the tournament is listed there once the host has made it. Open it and join.</li>
                <li>Tap <strong>Ready</strong>. The first round begins when everyone is ready, and you tap Ready again before each round.</li>
                <li>Keep the app open and the screen on while you wait. If your phone or tablet locks, you drop out of the room: open the app, join again if you need to, and tap Ready again.</li>
            </ol>
            <p>Arriving late? You can still join. You take a bot's seat if there is one, or play from the next round, and each round you missed gets a random score from that round, leaving out the highest and lowest.</p>
        </details>

        <details>
            <summary>How does voice chat work?</summary>
            <p>Tap the microphone in a lobby or at a table, and allow the microphone when your device asks. In a tournament you talk with everyone while you wait, and with your own table (and anyone watching it) during a round. If you said no to the microphone before, turn it back on for BAB Online in your device's settings, or in your browser's settings for babonline.io.</p>
            <p>Sitting in the same room as another player? Use headphones, or keep only one microphone on, so that you don't hear an echo.</p>
        </details>

        <details>
            <summary>I forgot my password</summary>
            <p>Email <a href="mailto:${SUPPORT_EMAIL}">${SUPPORT_EMAIL}</a> with your username and we'll send you a link to choose a new one. The link works for 24 hours. Capital letters count in your username and your password. After several wrong tries, sign-in is blocked for 15 minutes, so wait a little and try again.</p>
        </details>

        <details>
            <summary>I'm having connection issues</summary>
            <p>If you're getting disconnected or can't join a game:</p>
            <ol>
                <li>Check your internet connection, and try switching between Wi-Fi and cellular data.</li>
                <li>Close and reopen the app (or reload the page): it reconnects and puts you back in any game in progress.</li>
                <li>If you were in a game, you have 60 seconds to come back before the other players can give your seat to a bot.</li>
            </ol>
            <p>Still stuck? Email <a href="mailto:${SUPPORT_EMAIL}">${SUPPORT_EMAIL}</a>.</p>
        </details>


        <details>
            <summary>How do I delete my account?</summary>
            <p>You can delete your account directly in the app. On iOS and Android, open <strong>Settings</strong> (the gear icon in the main room) and tap <strong>Delete Account</strong>; on the web, open your <strong>profile page</strong> and click <strong>Delete Account</strong>. You'll confirm with your password, and your account, statistics, profile picture, block list, and push addresses (for game notifications and widgets) are deleted immediately, and your username is replaced with "[deleted]" in game records and tournament records. Reports, the admin log, and other players' block lists keep your username, and so do a tournament still running or only just ended that you played in (in its saved standings, until about 10 minutes after it ends, or up to about 2 hours while players stay to look at the results) and a casual game whose lobby you were in but did not play in (until it ends); your chat messages are removed from the saved state of any game or tournament still in progress. The <a href="/privacy">Privacy Policy</a> explains why. (When we delete an account for you by email, block lists drop the username too.)</p>
            <p>You may also email <a href="mailto:support@zalberico.com">support@zalberico.com</a> with your username and we will delete your account within 48 hours.</p>
        </details>


        <details>
            <summary>What data do you collect?</summary>
            <p>Your username, a hashed password, your profile picture, your game statistics and game records, the record of each tournament you finished (its final standings, winners and cut for a buck result, shown on your profile), the players you block, any reports you file, and, if you turn on game notifications, that device's push address (Apple or Google delivers them). If you add our widget on an iPhone, iPad or Mac, we store a push address for it too, so it can update when games change. Our server logs record your IP address when you sign in with your password, and our host, Railway, logs the IP address of each connection. While a game or tournament is in progress, its state and chat are saved so it can continue after a server update, and deleted when it ends (about 10 minutes after, or up to about 2 hours while players stay to look at the results, for a tournament's final standings; within a day at most). Main room and game lobby chat is not saved (a tournament's chat is, from when it is created), and voice chat goes directly between the people in a game's voice chat and is never recorded (when needed, Cloudflare relays the encrypted audio and cannot listen to it). Voice in a tournament, in its lobby and at its tables, may instead go through Cloudflare's servers, which could technically access it and which see your IP address; we never record that either. We do not collect your real name, email address, location, or device identifiers (other than those push addresses), and there are no ads or tracking. See our <a href="/privacy">Privacy Policy</a> for full details.</p>
        </details>
    </section>

    <section class="section" aria-labelledby="contact">
        <h2 id="contact">Contact us</h2>
        <div class="contact">
            <div class="panel">
                <h3>Email</h3>
                <p><a href="mailto:${SUPPORT_EMAIL}">${SUPPORT_EMAIL}</a></p>
                <p class="meta">For help with your account, a player to report, or anything else.</p>
            </div>
            <div class="panel">
                <h3>Bugs and ideas</h3>
                <p><a href="${ISSUES_URL}">github.com/dannytakahashi/bab-online/issues</a></p>
                <p class="meta">Issues there are public, so please don't post personal information.</p>
            </div>
        </div>
    </section>
</div>`,
    }));
});

// Privacy policy: every sentence of the policy itself is pinned by the tests
router.get('/privacy', (req, res) => {
    res.send(sitePage({
        path: '/privacy',
        title: 'Privacy Policy · BAB Online',
        description: 'What BAB Online collects, who can see it, how long it is kept, and how to delete your account.',
        body: `
${pageHead({
            eyebrow: 'Privacy Policy',
            title: 'Your data at BAB Online',
            lede: 'BAB Online collects only what the game needs to run. There are no ads, no tracking, no analytics, and we never sell your data.',
        })}
<div class="wrap wrap--prose prose">
    <p class="meta"><strong>Last updated:</strong> ${POLICY_DATE}</p>

    <div class="panel panel--gold">
        <h2 id="summary">The short version</h2>
        <ul>
            <li>An account is a username and a password, which we store only as a hash. We don't ask for your real name, email address or phone number.</li>
            <li>Your username, picture, statistics and game records are public. Reports, block lists, sign-in sessions and logs are not.</li>
            <li>Chat goes to the other players in the room. Voice chat is never recorded.</li>
            <li>You can delete your account in the app at any time. It's deleted right away, and your username becomes "[deleted]" in game records.</li>
            <li>Railway hosts the game, Cloudflare and Google help connect voice calls, and Apple and Google distribute the apps and deliver game notifications if you turn them on (Apple also tells our widget when to update). Nobody else gets your data.</li>
        </ul>
        <p class="meta">This summary is for convenience: the full policy below is what applies.</p>
    </div>

    <nav class="panel" aria-labelledby="toc-title">
        <h3 id="toc-title">On this page</h3>
        <ul class="toc">
            <li><a href="#collect">What We Collect</a></li>
            <li><a href="#chat">Chat and Voice</a></li>
            <li><a href="#visible">Who Can See Your Data</a></li>
            <li><a href="#use">How We Use Your Data</a></li>
            <li><a href="#processors">Where It's Stored and Who Processes It</a></li>
            <li><a href="#retention">How Long We Keep It</a></li>
            <li><a href="#deletion">Data Deletion</a></li>
            <li><a href="#children">Children's Privacy</a></li>
            <li><a href="#changes">Changes</a></li>
            <li><a href="#contact">Contact</a></li>
        </ul>
    </nav>

    <h2 id="collect">What We Collect</h2>
    <ul>
        <li><strong>Account:</strong> your username and your password, stored only as a bcrypt hash. We don't ask for your real name, email address, or phone number.</li>
        <li><strong>Sign-in sessions:</strong> for each device that stays signed in (up to 5), a hashed sign-in token and when it was created and last used. A session stops working 90 days after its last use. The token itself is kept on your device (the iOS Keychain, encrypted with an Android Keystore key on Android, or your browser's storage). An account that hasn't been used since November 7, 2026 may still hold one older sign-in token stored as is, without the 90-day limit; it is replaced with a hashed one the next time it is used.</li>
        <li><strong>Profile:</strong> the stock picture you chose, or a picture you uploaded. Other players only ever see a copy we re-encode with its metadata (such as photo location) removed, and new uploads are normally stored that way too. A picture uploaded before November 8, 2026 may still be stored as it was uploaded, metadata included, until you replace it or delete your account.</li>
        <li><strong>Games:</strong> your statistics (wins, losses, points, bids and tricks), your skill rating and a record of each finished game: the usernames of the people who played, the bots' names, the scores, each seat's statistics for that game, how many times each seat used /help (and whether that made it a bot-assisted game for that player), and when it ended. We also keep the bids and cards of each hand and which of them followed advice from /help or the tutorial. In games that start with four people, the players can read the bids and cards back in Game History; in games with bots we keep them only to work out skill ratings.</li>
        <li><strong>Games in progress:</strong> while a game or tournament is running, its state is saved to our database so it can continue after a server update: who is in each seat, each player's cards, bids, tricks and scores, how many times each player has used /help, the game log, and its chat (including spectators' messages), and for a game started from a lobby, the lobby's name and the usernames of its members (including members who sat out and watched); for a tournament, from when it is created, also its name, players, scoreboard and chat. It is normally deleted when the game ends, or about 10 minutes after a tournament ends (up to about 2 hours while players stay to look at its final standings), and always within a day.</li>
        <li><strong>Tournaments:</strong> a record of each finished tournament: its name, its host's username, the usernames of the players who finished it, the final standings (each player's score in every round and in total, including players who left before the end), the winners, the cut for a buck result if one was played (who took part, how many rounds it took, and who won), and when it started and ended.</li>
        <li><strong>Game notifications:</strong> if you turn on game notifications in the app's settings, we store that device's push address (sent through Apple or Google), with your username, the app's version and the type of device, to tell you when someone starts a game. Turning it off or deleting your account removes it.</li>
        <li><strong>Widget:</strong> if you add our widget on an iPhone, iPad or Mac, it uses that device's sign-in token to ask our server for the open lobbies and games in progress. On versions of iOS and macOS that let us tell a widget to update, we also store a push address for it, with your username and the type of device. It is deleted when you delete your account, or about 14 days after the widget last asked (for example once you remove it or sign out).</li>
        <li><strong>Safety:</strong> the players you block, reports you file (who you reported, the reason you wrote, where it happened, and when), and reports other players file about you.</li>
        <li><strong>Admin records:</strong> when an admin acts on an account or a report (for example a rename, a password reset link, or a deletion), a log entry with the admin's username, the account's username, the action, its result, a short note, and the time. A signed-in player who tries to use an admin function is logged the same way, with their username. Password reset links are stored only as a hash.</li>
        <li><strong>Server logs:</strong> the server logs events such as sign-ins, sign-ups, wrong passwords, blocks and unblocks (who blocked whom), reports (who reported whom, not the reason), and errors, with the usernames involved. A sign-in with your password also logs your IP address, and so does a sign-in, account deletion, or sign-up that is refused after too many attempts. Railway, our host, also records the IP address of every connection to our site in its own request logs. We use these logs to fix problems and to stop password guessing and spam sign-ups. When the app hits an error it may send us a short technical report (the error message and where it happened), logged with your username if you are signed in. Reports are meant for code only: before a report is logged we remove email addresses, IP addresses, long numbers, the query part of links, and quoted text other than code names.</li>
    </ul>
    <p>We don't collect your location, contacts, photo library, or device identifiers (other than the push address of a device where you turn on game notifications or add our widget). The app contains no analytics or advertising code, and our website sets no cookies.</p>

    <h2 id="chat">Chat and Voice</h2>
    <p><strong>Text chat</strong> is filtered for profanity and shown to the other players in the room. It is never written to our application's logs. The server keeps the last 50 main room messages and each game lobby's chat in memory only. A game's or tournament's chat is saved to our database with the rest of the game while it is in progress (see "Games in progress" above), so it can continue after a server update, and is deleted with it.</p>
    <p><strong>Voice chat</strong> is optional and needs your permission to use the microphone; we never record it. At a casual table or in a game lobby, audio is encrypted and goes directly, over WebRTC, between the devices of the people in a game's voice chat (players and, in casual games, spectators); our server only passes along the messages that set up the call. To set up the call your device contacts a STUN server (Cloudflare's, or Google's public ones), which sees your IP address. When a direct connection isn't possible, the encrypted audio is relayed through Cloudflare, which sees the IP addresses involved but cannot listen to the audio. As in any peer-to-peer call, the people in that voice chat can see your IP address. In casual games, people watching can listen and, if allowed, talk.</p>
    <p><strong>Voice in a tournament</strong>, in its lobby and at its tables, either works the same way, directly between the devices of the people in that voice chat, or goes through Cloudflare's servers, which receive it from you and pass it on to the others there. When it goes through Cloudflare's servers, it is encrypted on the way to and from Cloudflare but not end to end, so Cloudflare could technically access it. The other people there do not see your IP address through it, but Cloudflare does. We never record it either way. People in the tournament who are watching one of its tables can listen and talk there.</p>
    <p><strong>Same room.</strong> People in one physical room can mark each other as in the same room, so each one's device turns the other's voice down (it already reaches them through the air). When two people in a voice chat seem to connect from the same network (the same IP address, or the same IPv6 network), the app may suggest it. The server compares the addresses in memory only: it never shows them to anyone and never writes them to its logs. Who is marked is kept in memory only, never in our database; our logs note a mark by username, without any address.</p>

    <h2 id="visible">Who Can See Your Data</h2>
    <p>Your username, profile picture, and statistics are public: they appear on the leaderboard, in player search and profiles, and at the table, and anyone can see them, even without an account. So do game records (who played, the scores, and when) on the Records page, and tournament records (the tournament's name and date, how many players finished it, the winners, where the player placed, and who won cut for a buck) on the profiles of the players who finished them; Cut for a buck wins also count toward a title on the Records page. Reports, block lists, sessions, and logs are never shown to other players; admins can see reports and the admin log.</p>

    <h2 id="use">How We Use Your Data</h2>
    <p>Only to run the game: showing your name and picture to other players, keeping leaderboards and records, reconnecting you to games in progress, including after a server update, handling reports and blocks, and protecting accounts from abuse. We don't use it for advertising or profiling.</p>

    <h2 id="processors">Where It's Stored and Who Processes It</h2>
    <ul>
        <li><strong>Railway</strong> hosts our server, its logs, and our MongoDB database, in the United States.</li>
        <li><strong>Cloudflare</strong> provides the voice relay and its STUN server, and voice in a tournament, in its lobby and at its tables, may go through its servers (see Chat and Voice).</li>
        <li><strong>Google</strong> runs the public STUN servers the app uses for voice when Cloudflare's relay is unavailable; they see your IP address only. Google also distributes the Android app through Google Play. If you agreed on your device to share usage and diagnostics, Google Play may share anonymous crash reports and usage statistics with us.</li>
        <li><strong>Apple</strong> and <strong>Google</strong> deliver game notifications, if you turn them on: Apple to iPhones, iPads and Macs, Google to Android devices. They receive the device's push address and the notification's text (who is starting a game). Apple also delivers the signal that tells our widget to update: it receives the widget's push address and no text or names.</li>
        <li><strong>Apple</strong> distributes the iOS app. If you agreed on your device to share analytics with app developers, Apple may share anonymous crash reports and usage statistics with us.</li>
    </ul>
    <p>We don't sell, rent, or share your data with anyone else, unless the law requires it.</p>

    <h2 id="retention">How Long We Keep It</h2>
    <ul>
        <li><strong>Account, profile, statistics, and block list:</strong> until you delete your account.</li>
        <li><strong>Sign-in sessions:</strong> they stop working 90 days after their last use, and are deleted with your account.</li>
        <li><strong>Game notification push addresses:</strong> until you turn game notifications off on that device or delete your account, or until Apple or Google tells us the address no longer works.</li>
        <li><strong>Widget push addresses:</strong> until about 14 days after the widget last asked for the list of games, until Apple tells us the address no longer works, or until you delete your account.</li>
        <li><strong>Game records:</strong> kept as the game's history. If you delete your account, your username in them is replaced with "[deleted]".</li>
        <li><strong>Tournament records:</strong> kept as the tournament's history. If you delete your account, your username in them is replaced with "[deleted]".</li>
        <li><strong>Reports and the admin log:</strong> kept as a moderation and safety record; they are not deleted automatically.</li>
        <li><strong>Password reset links:</strong> valid for 24 hours and deleted from our database about a week after they expire.</li>
        <li><strong>Old usernames:</strong> if an admin renames your account or merges it into another, the old username stays as a redirect to your account (and stays reserved) until your account is deleted.</li>
        <li><strong>Server logs:</strong> kept by Railway, including its request logs, for a limited time (at most 30 days), then deleted.</li>
        <li><strong>Games in progress:</strong> until the game ends, or about 10 minutes after a tournament ends (up to about 2 hours while players stay to look at the results), and at most one day. Copies in backups expire as described below.</li>
        <li><strong>Backups:</strong> if we keep backups of the database for recovery, deleted data disappears from them as they expire, within 3 months.</li>
    </ul>

    <h2 id="deletion">Data Deletion</h2>
    <p>You can permanently delete your account directly in the app: open <strong>Settings → Delete Account</strong> (iOS and Android) or your <strong>profile page → Delete Account</strong> (web) and confirm with your password. <a href="/delete-account">How to delete your account</a> has the steps, also without the app. This immediately deletes your account, password hash, sign-in sessions, statistics, profile picture, block list, and push addresses (for game notifications and widgets), cancels any open password reset link, deletes any old usernames that redirect to your account, replaces your username with "[deleted]" in game records and tournament records, and removes your chat messages from the saved state of any game or tournament still in progress.</p>
    <p>Some records keep your username, and why:</p>
    <ul>
        <li><strong>Reports</strong> you filed or that were filed about you stay, marked as belonging to a deleted account, so the moderation history is not lost.</li>
        <li><strong>The admin log</strong> keeps the usernames recorded at the time, as a record of what admins did and of attempts to use admin functions.</li>
        <li><strong>Your username</strong> itself stays reserved for 30 days after you delete your account, so nobody else can sign up with it right away; then it is released.</li>
        <li><strong>Other players' block lists</strong> keep your username when you delete your account in the app, so deleting an account and signing up again with the same name can't be used to get around a block. When we delete an account for you (for example at your request by email), we remove the username from block lists too.</li>
        <li><strong>A tournament you played in</strong> that is still running or has only just ended (also one you left) keeps your username in its saved state while it runs and for about 10 minutes after it ends (up to about 2 hours while players stay to look at its final standings), then that copy is deleted. Its tournament record shows "[deleted]" instead of your username.</li>
        <li><strong>A casual game whose lobby you were in</strong> but did not play in (for example, one you sat out and watched) keeps your username in its saved state, as one of the lobby's members, until the game ends, then it is deleted.</li>
        <li><strong>Server logs and backups</strong> expire on the schedule above.</li>
    </ul>
    <p>You may also email <a href="mailto:support@zalberico.com">support@zalberico.com</a> if you prefer; we will process the request within 48 hours.</p>

    <h2 id="children">Children's Privacy</h2>
    <p>BAB Online does not knowingly collect data from children under 13. The game contains no advertising, in-app purchases, or tracking. If you believe a child under 13 has created an account, email us and we will delete it.</p>

    <h2 id="changes">Changes</h2>
    <p>If we update this policy, the changes will be posted on this page with an updated date.</p>

    <h2 id="contact">Contact</h2>
    <p>Email: <a href="mailto:support@zalberico.com">support@zalberico.com</a></p>
    <p>Bug reports &amp; feature requests: <a href="https://github.com/dannytakahashi/bab-online/issues">github.com/dannytakahashi/bab-online/issues</a> (issues there are public, so please don't post personal information)</p>
    <p>See our <a href="/support">Support Page</a> for FAQs and more information.</p>
</div>`,
    }));
});

// Terms of Use: includes the zero-tolerance UGC policy required by App Store Guideline 1.2
router.get('/terms', (req, res) => {
    res.send(sitePage({
        path: '/terms',
        title: 'Terms of Use · BAB Online',
        description: 'The rules for using BAB Online, including its zero-tolerance policy for abusive content.',
        body: `
${pageHead({
            eyebrow: 'Terms of Use',
            title: 'Playing fair at BAB Online',
            lede: 'The short rules for using the game, and how we keep its tables friendly.',
        })}
<div class="wrap wrap--prose prose">
    <p class="meta"><strong>Last updated:</strong> ${POLICY_DATE}</p>
    <h2 id="acceptance">Acceptance</h2>
    <p>By creating an account or playing BAB Online you agree to these terms. If you do not agree, do not use the service.</p>

    <h2 id="user-conduct">User Conduct — Zero Tolerance for Objectionable Content</h2>
    <p>BAB Online includes text chat and voice chat with other players. There is <strong>no tolerance for objectionable content or abusive behavior</strong>, including but not limited to:</p>
    <ul>
        <li>Harassment, threats, or hate speech</li>
        <li>Obscene, sexual, or violent content</li>
        <li>Offensive usernames, lobby names, or profile pictures</li>
        <li>Spam or impersonation</li>
    </ul>
    <p>Violations may result in immediate account termination without notice.</p>

    <h2 id="moderation-tools">Moderation Tools</h2>
    <p>You can <strong>report</strong> any player and <strong>block</strong> any player from within the app (block hides their chat messages from you immediately). Reports are reviewed within 24 hours, and offending users may be removed.</p>

    <h2 id="accounts">Accounts</h2>
    <p>You are responsible for your account. You may delete your account at any time in the app (Settings → Delete Account on iOS and Android, profile page on web, or see <a href="/delete-account">how to delete your account</a>); see the <a href="/privacy">Privacy Policy</a> for what deletion removes.</p>

    <h2 id="service">Service</h2>
    <p>BAB Online is provided free of charge, as-is, with no warranty. We may modify or discontinue the service at any time.</p>

    <h2 id="contact">Contact</h2>
    <p>Email: <a href="mailto:support@zalberico.com">support@zalberico.com</a></p>
</div>`,
    }));
});

// How to delete an account, without the app and without signing in: Google
// Play's account deletion URL. What is kept must match /privacy (Data Deletion)
router.get('/delete-account', (req, res) => {
    const mac = MAC_APP_STORE_LIVE
        ? `
        <li><strong>In the Mac app:</strong> open <strong>BAB Online → Settings…</strong>, choose <strong>Account</strong>, click <strong>Delete Account…</strong> and confirm with your password.</li>`
        : '';
    res.send(sitePage({
        path: '/delete-account',
        title: 'Delete your account · BAB Online',
        description: 'How to delete your BAB Online account, what is deleted, and what is kept.',
        body: `
${pageHead({
            eyebrow: 'Your account',
            title: 'Delete your BAB Online account',
            lede: "You can delete your BAB Online account and its data at any time. You don't need the app for it.",
        })}
<div class="wrap wrap--prose prose">
    <h2 id="how">How to delete it</h2>
    <ol class="steps">
        <li><strong>On the website:</strong> sign in at <a href="/">babonline.io</a>, open your <strong>profile page</strong> (your name in the main room), click <strong>Delete Account</strong> and confirm with your password.</li>
        <li><strong>In the Android or iOS app:</strong> open <strong>Settings</strong> (the gear icon in the main room), tap <strong>Delete Account</strong> and confirm with your password.</li>${mac}
        <li><strong>By email:</strong> if you can't sign in, write to <a href="mailto:${SUPPORT_EMAIL}?subject=Delete%20my%20BAB%20Online%20account">${SUPPORT_EMAIL}</a> with your username. We delete the account within 48 hours, after checking that it is yours.</li>
    </ol>

    <h2 id="deleted">What is deleted</h2>
    <p>Right away, for good: your account, password hash, sign-in sessions, statistics, profile picture, block list and push addresses (for game notifications and widgets), and any old usernames that redirect to your account. Your username is replaced with "[deleted]" in game records and tournament records, and your chat messages are removed from the saved state of any game or tournament still in progress.</p>

    <h2 id="kept">What is kept, and for how long</h2>
    <ul>
        <li><strong>Your username</strong> stays reserved for 30 days, so nobody else can sign up with it right away; then it is released.</li>
        <li><strong>Reports</strong> you filed or that were filed about you, and the <strong>admin log</strong>, stay as a moderation and safety record; they are not deleted automatically.</li>
        <li><strong>Other players' block lists</strong> keep your username when you delete your account yourself. When we delete it for you (by email), it is removed from them too.</li>
        <li><strong>A tournament you played in</strong> that is still running or has only just ended keeps your username in its saved state until about 10 minutes after it ends (up to about 2 hours while players stay to look at the results), and <strong>a casual game whose lobby you were in</strong> but did not play in, until it ends.</li>
        <li><strong>Server logs</strong> are kept for at most 30 days, and <strong>backups</strong>, if we keep any, expire within 3 months.</li>
    </ul>
    <p>The <a href="/privacy">Privacy Policy</a> has the details. Questions: <a href="/support">Support</a> or <a href="mailto:${SUPPORT_EMAIL}">${SUPPORT_EMAIL}</a>.</p>
</div>`,
    }));
});

module.exports = router;
