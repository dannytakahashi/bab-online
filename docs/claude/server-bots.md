# Server bots: strategy, search, traces and quips

Never auto-loaded: open it for `server/game/bot/` (`BotStrategy.js`, `personalities.js`, `cardMemory.js`, `bidModel.js`, `playSearch.js`, `BotController.js` with its bot timers, fallbacks and quips) and the decision traces /help reads. Rules every session needs are in `server/CLAUDE.md`; this file holds the detail. Keep it current in present tense; history goes in PR bodies, never here.

## Bot players and personalities

- Bot socketIds are `bot:{username}:{uuid}`; the AI is `server/game/bot/BotStrategy.js`. Card play is contract-aware: `BotController.processBotPlay` passes a play context (team bids / tricks / bores) into `decideCard`.
- Personalities (`personalities.js`) define `bidStyle` + `playStyle` consumed by the strategy; Mary is the sim-tuned optimal baseline, the others slight measured variations.
- Play reads the unseen hands through `BotStrategy.buildCardView` (voids, who is out of trump, caps on each player's best trump, all from the bot's own card memory); `PLAY_TUNING` holds the switch for each play rule that uses it (low ruffs, boss / low trump leads, void rules; `sim/README.md` "Play inference" and "Combined play").
- Card memory is pure in `bot/cardMemory.js` (`BotPlayer` delegates); `fromHistory(trump, trickHistory, openTrick)` builds the same snapshot with no BotPlayer.
- Benchmark with `npm run sim` against the frozen legacy snapshot `sim/legacyStrategy.js`.

## Bidding model

- Bidding on 2+ card hands with no bore on the table is expected-value bidding over fitted tables in `bot/bidModel.js` (GENERATED: `simulate.js --records`, then `sim/fitBidModel.js`; refit after any bidding or card-play change, recipe in `sim/README.md`).
- A bot-decision change also changes the wire golden (`UPDATE_WIRE_GOLDEN=1`, `server/socket/__tests__/wireGolden.test.js`) and the iOS event-log fixtures (`npm run ios:fixtures`, then the iOS replay XCTests). `iOSClient/BABOnlineTests/Fixtures/kept/kept-bots-s12.json` is kept by hand for the tests that need a B + 2B hand or an over-trump (`iOSClient/CLAUDE.md`, iOS project).

## Play search

- With 7 cards or fewer in hand, card play is searched (`bot/playSearch.js`, called from `BotStrategy.selectOptimalCard`): the bot samples deals of the unseen cards consistent with shown voids, forced plays under a HI-joker lead, a last seat that lost a trick (a read only, since nothing forces a void last seat to ruff: lifted for good once that player shows a card above it, dropped when it leaves too few deals) and, by weighting, the bids; solves each exactly (all hands open) and plays the card with the best average hand score (own points minus the opponents' under the real contract). Last to play, it only considers winners when the trick can be won.
- The rule-based card stands on an exact tie, above 7 cards, and when the bot's memory does not cover the whole hand (a contradiction or a gap). A lazy / resign / AFK bot seated mid-hand has full memory: `seatLifecycle.createSeatBot` replays `game.trickHistory` and the open trick (`tableView.openTrick`) through `BotPlayer.replayCardMemory` (`server/socket/__tests__/seatBotMemory.test.js`).
- An exception inside the search plays the rule card, counts in `SEARCH.errors` (`simulate.js` prints `searchErrorCount`), and `BotStrategy.noteSearchError` logs a `gameLogger.warn` for the first and then at most one per 5 minutes (`SEARCH_ERROR_LOG`: error message, hand size and the count held back, never a card).
- Determinism: the sampler is seeded from the position and the effort limit is a node count (`SEARCH` in playSearch.js: `maxCards` / `maxCardsLead` 7, `samples` 64, `minSamples` 8, `nodeBudget` 200000, `nodeHardCap` 300000; about 10 ms worst case on a laptop core), never a clock or `Math.random`, so sims, goldens and fixtures stay reproducible. Any change is a bot-decision change (re-record).
- `Math.*` functions are bound to locals in playSearch.js on purpose: lookups through Jest's sandboxed global made the solver about 10x slower.
- `server/demo/__tests__/ambientGameVisibility.test.js` sets `SEARCH.maxCards = 0` for its full-cycle test (about 20,000 bot plays on fake timers).

## Decision traces

- Read by the /help explainer (`server/game/assist`, `docs/claude/assist.md`; called from `server/socket/assistHandlers.js`).
- `calculateOptimalBid` / `decideBore` take an optional last `trace` and fill `trace.bid`: `path` 'bore:lock' | 'bore:sweep' | 'bore:escalate' | 'bore:big' | 'ev' | 'rule', with the numbers that path used (`sweepP` / `sweepThreshold`, `ownMean`, `partnerBid`, `partnerOver`, `zeroRedeals`, `evs`, `riskAdjustment`, `lockedFloor`, `picked`, `floored`, `capped`, `rule` tags).
- `selectLead` / `selectFollow` / `selectDiscard` take a last `trace`; each return goes through `note(trace, code, card, facts)` (`trace.path`; the last entry is the terminal code, e.g. 'L.cashBoss', 'F.winSure', 'D.voidShortest').
- `selectOptimalCard(..., personality, opts)` with `opts {trace, searchOptions, onError}` records `contract`, `ruleCard` and the search's `stats` (`searchCard`, `stats.detail`: per-candidate `totals`, `tricks`, `makes`, `sets` over `samples`); takes SEARCH overrides (`{maxCards: 0}` = rules only) and an `onError` in place of `noteSearchError` (so `SEARCH.errors` stays the bots' count).
- Bots never pass any of it: each hook is one falsy check. `server/game/bot/__tests__/decisionTrace.test.js` plays seeded games with and without a trace on every decision and requires identical bids, cards, tricks, scores and `Math.random` position.

## Bot faults and fallbacks

- A strategy that throws, or a bid / card the `applyBid` / `checkPlay` checks refuse (a bot card is checked with `checkPlay` first, so its hand never reorders), logs `gameLogger.error` 'Bot bid refused, bidding the safe bid' / 'Bot play refused, playing the first legal card' (game id, position, bot, stage, hand size, the choice, reason / error, running count) and plays `rules.safeBid(playerBids)` ('0', or '1' for the last bidder over three zeros, so failing bots cannot redeal forever; Get Your Bid uses `gybSafeBid`) / `rules.firstLegalCard` (hand order).
- `botController.fallbacks {bid, play}` counts them since startup.
- `simulate.js` applies the same checks and fallbacks and reports `incidentCount`, `bidIncidentCount`, `exceptionCount`, `searchErrorCount` (all 0 when healthy).
- Tests: `server/socket/__tests__/botFaults.test.js`.

## Table quips

- All through `BotController.sendBotChat` (room `chatMessage` + a 'chat' game-log line, cancelled with the bot's timers), in every game (tournaments and the ambient game included).
- Sharon on clubs / diamonds trump (`handleTrumpRevealed`, delay `BOT_TRUMP_QUIP_MS`); Mike / Zach / Danny after a set or a sandbag (`handleHandCompleteChat`).
- "he sends a boy" (`handleCardPlayedChat`, called after every accepted play from `playCard` and `processBotPlay`): a plain trump 2 or 3 (never a joker) that is the first trump of a trick whose lead is not trump (a joker lead counts as trump) and could still be over-trumped (`canBeOverTrumped`, public state only); a cheap ruff winning for now, by anyone. One bot of the OTHER team (seat parity) that still holds its seat says it: `SENT_A_BOY.chance` 0.35 per such ruff, at most once per `cooldownTricks` 3 tricks per game (`sentABoyTricks`, counted in `notifyTrickComplete`, dropped by `cleanupGame`), delay from `BOT_CHAT`. Tests: `server/game/bot/__tests__/sentABoy.test.js`.
- "alls we gotta do is not be stupid" (`handleHandDealtChat`, called by `dealHand` after every deal, the all-zero redeal included): the game's final hand (the end of `HAND_PROGRESSION`, `nextHandSize` 0: the 13) is dealt with one team ahead by `NOT_BE_STUPID.minLead` 50 points or more (`game.score` difference); one bot of the LEADING team (seat parity) that still holds its seat says it, `NOT_BE_STUPID.chance` 0.6, decided once per game (`notBeStupidGames`, marked at the first deal of the final hand whatever the roll, so a redeal never rolls again; dropped by `cleanupGame`); a leading team with no bot says nothing. Salts `notBeStupid`, `:who`, `:delay`; a throw is logged and the deal goes on. Tests: `server/game/bot/__tests__/notBeStupid.test.js`.
- Rolls come from `botController.chatRoll` (default `playRoll`: FNV-1a over gameId, hand, cardIndex and a salt, never `Math.random`), so seeded runs keep their RNG stream; the lines they add are in the wire golden and iOS fixtures. Tests replace `chatRoll`.

## Lazy-bot timers

- Lazy, resign and draw-leaver bots are seat bots and schedule through `BotController.scheduleBotAction` (keys `${gameId}:${botSocketId}:bid|play|draw`; chat `${gameId}:${botSocketId}:chat:<n>` from `sendBotChat`). `/active` -> `unregisterBot` -> `cancelBotActions` clears every key of that bot (chat and suspended actions included); `cleanupGame` clears by game prefix. Tests: `server/socket/__tests__/botTiming.test.js`, `presence.test.js`.
