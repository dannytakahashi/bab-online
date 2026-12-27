# Bot Simulation Harness

Plays full 13-hand bot-vs-bot games using the **real** `BotPlayer`/`BotStrategy`
and `rules.js`, with an orchestration loop that mirrors
`server/socket/gameHandlers.js` (team bids, bores, multipliers, redeals,
rainbows, scoring, memory notifications). Use it to tune strategy changes and
catch regressions: every chosen card is re-validated against
`rules.isLegalPlay` and every bid against `rules.isValidBid`; illegal cards,
refused bids, thrown exceptions and play-search errors are reported. A healthy
strategy reports **zero of all four** (`incidentCount`, `bidIncidentCount`,
`exceptionCount`, `searchErrorCount`).

## Usage

```bash
npm run sim                                   # all experiments, 2000 games each (~10s)
npm run sim -- --games 8000                   # tighter confidence (~±1.1%)
npm run sim -- --exp legacy                   # current Mary vs frozen pre-tuning Mary
npm run sim -- --exp personalities            # each personality+Mary vs Mary+Mary
npm run sim -- --team mary,danny --vs legacy:mary,legacy:mary
```

Personality specs: `mary | sharon | danny | mike | zach`, optionally prefixed
with `deep:` for the bots as the server seats them, with the play-outs of the
12- and 13-card hands ("Play-outs" below; about 1 s a game), or with
`legacy:` to use `legacyStrategy.js` — a frozen June-2026 snapshot of
`BotStrategy.js` kept as a fixed benchmark. Never edit the legacy file; its
value is that it never changes.

One caveat: the harness always feeds Zach's partner history with the CURRENT
policy (bore hands skipped), so `legacy:zach` is not a bit-perfect
reproduction of the old adaptive behavior (which recorded bores as bid 0).
Mary-pair comparisons (`legacy:mary,legacy:mary`) are exact and are the
benchmark that matters.

Matchups are seat-balanced (each pair plays both team seatings), so an even
matchup reads 50.0%. The RNG is seeded (`--seed`); identical invocations are
fully reproducible.

## Reading results

- `results[]` — win rate of `teamX` with a 95% CI, plus average score delta.
  Identical strategies should read 50% within the CI.
- `personalities{}` — per-spec bid/set/bore/accuracy stats pooled across all
  matches in the run. `legacy:` specs are tracked separately.
- `byHandSize{}` — redeal rate, combined team bid as a fraction of available
  tricks, bore frequency.
- `incidentCount` / `bidIncidentCount` / `exceptionCount` — must be 0 (an illegal card, a bid `rules.isValidBid` refuses, a throw; each is replaced by the server's own fallback, the first legal card or `rules.safeBid`, as `BotController` does live).

## Baseline (June 2026, pre-tuning legacy snapshot, 4000 games/match)

| Matchup | Win rate (X) |
|---|---|
| mary vs mary (control) | 50.6% ±1.6 |
| mary vs legacy:mary (identical code at snapshot time) | 50.8% ±1.6 |
| sharon+mary vs mary+mary | 49.6% ±1.6 |
| danny+mary vs mary+mary | 51.3% ±1.6 |
| zach+mary vs mary+mary | 51.5% ±1.6 |
| mike+mary vs mary+mary | 48.1% ±1.6 |

Notable legacy-snapshot facts (from the June 2026 evaluation): Danny and Zach
beat Mary because their "aggressive" modifiers partially corrected her
systematic underbidding; ~70% of 1-card deals and ~50% of 2-card deals were
all-zero-bid redeals; bots bid only ~52–68% of available tricks on hands ≥3
cards. Tuning goals are measured against these numbers.

## Head-to-head A/B against a snapshot (`--baseline`)

To measure a strategy change, copy `BotStrategy.js` from the base commit to a
file with absolute `require` paths, then play the working tree against it:

```bash
git show origin/main:server/game/bot/BotStrategy.js \
  | sed "s#require('../rules')#require('$PWD/server/game/rules')#; s#require('./personalities')#require('$PWD/server/game/bot/personalities')#" \
  > /tmp/BotStrategy.base.js
node server/game/bot/sim/simulate.js --baseline /tmp/BotStrategy.base.js \
  --team mary,mary --vs base:mary,base:mary --games 16000 --seed 11
```

At 16000 games the 95% CI is ±0.77%; identical strategies read 50% within it.
Tune on other seeds than the ones you report.

## Bore tuning, round 2 (November 2026, 16000 games/match)

Small-hand bores (1–5 cards) are now decided by `analyzeLeadSweep`, an
analytic P(sweep | we hold the lead) that weighs every possible opponent trump
holding exactly and reads opponents' bids: bore at P ≥ 0.6, or ≥ 0.9 after an
opponent bid a number (the model is badly optimistic there). Counter-bores
over an opponent need a true lock (`countLockedWinners` covers the hand); on 1
card the bot escalates partner's bore with any card. Thresholds were tuned on
seeds 201–204; the numbers below are on held-out seeds.

| Matchup (new vs `origin/main` snapshot) | Seed | Win rate (X) | Avg score delta |
|---|---|---|---|
| mary,mary vs base:mary,base:mary | 11 | 53.6% ±0.8 | +12.6 |
| mary,mary vs base:mary,base:mary | 12 | 53.3% ±0.8 | +11.5 |
| danny,zach vs base:danny,base:zach | 13 | 54.1% ±0.8 | +13.9 |

| Legacy benchmark (`--exp legacy --seed 14`) | Before | After |
|---|---|---|
| mary vs legacy mary | 58.7% ±0.8 | 62.1% ±0.8 |
| mary vs legacy danny+zach | 59.0% ±0.8 | 61.8% ±0.8 |

Mary's bore stats: attempt rate 1.4–1.5% of hands (main, mary-vs-mary
control) → 4.9–5.0% (seeds 11/12); success 91% → 82–83%; team set rate
8.6% → 8.8–8.9%. Bores fail more often
now, by design: a 2-card bore pays ±40 against roughly +10 to +20 for a plain
bid, so it stays +EV down to about a 60–65% sweep rate. A bid decision takes
at most ~1 ms (5-card hand). Zero incidents and zero exceptions in every run.

## Expected-value bidding (November 2026, 16000 games/match)

Players saw the bots "sandbag". Measured on Mary self-play before this change
(2000 games, seed 601): 65% of team-hands won more tricks than the team bid
(mean +1.19 tricks), and players hit their own bid exactly 42% of the time.
Play never throws tricks to match a bid: in 4th seat, where the check is
exact, no lost trick could have been won with another legal card (0 of
~68,000 after the contract was made, 0 of ~118,000 before), before and after
this change. So the gap was in the bid, and mostly in the hand evaluation
behind it (mid / low trump valued at 0.15 / 0.05 tricks on big hands against
~0.6 / ~0.35 in actual play).

On 3+ card hands with no bore on the table, `calculateOptimalBid` now
estimates a distribution of team tricks and bids the number that maximizes
expected team score (`BotStrategy.js`, "Expected-value bidding"):

- own tricks: fitted per-card values in `../bidModel.js` (by hand-size
  group), shifted by numeric opponent bids already made;
- partner: their bid plus their mean overtricks if they bid first, else an
  average over what a second-of-team partner bids;
- team tricks ~ Normal(mean, TEAM_SD, or the wider TEAM_SD_NO_TRUMP when a
  joker was flipped) discretized to 0..handSize, each bid
  scored with the real contract scoring (team bid capped at the hand size; an
  all-zero table's last 0 counts as a redeal).

Late game (progress >= 0.7, score difference > 30) leans to the highest
(behind) or lowest (ahead) bid within 2 points of the best. Danny / Sharon
lean up / down within 1.5 points; Zach swaps the population
partner-overtrick figure for his partner's observed one (shrunk toward it);
Mike keeps his 10% +1. 1-2 card hands and hands with a bore out keep the
previous rules (2-card hands moved to EV in the follow-ups below). The old evaluation-based rules (floor rounding, small-hand
caps, opponents-bid-60% and partner-bid-half trims) no longer apply to the
EV hands: the model reads those bids directly.

Refit recipe (the tables describe how the current bots play, so refit after
any bidding or card-play change; two or three rounds settle):

```bash
node server/game/bot/sim/simulate.js --exp baseline --games 4000 --seed 604 --records /tmp/bids.jsonl
node server/game/bot/sim/fitBidModel.js /tmp/bids.jsonl --note "..." > server/game/bot/bidModel.js
```

Tuned on seeds 31-51 and 601-604; the numbers below are on held-out seeds.

| Matchup (new vs `efb189a` snapshot) | Seed | Win rate (X) | Avg score delta |
|---|---|---|---|
| mary,mary vs base:mary,base:mary | 61 | 68.1% ±0.7 | +65.5 |
| mary,mary vs base:mary,base:mary | 62 | 68.2% ±0.7 | +66.1 |
| danny,zach vs base:danny,base:zach | 13 | 66.2% ±0.7 | +66.1 |

| Legacy benchmark (`--exp legacy --seed 14`) | Before | After |
|---|---|---|
| mary vs legacy mary | 62.1% ±0.8 | 79.1% ±0.6 |
| mary vs legacy danny+zach | 61.8% ±0.8 | 77.2% ±0.7 |

Calibration, Mary self-play (seed 601 before, seed 605 after; 2000 / 4000
games): player tricks minus bid +0.59 → +0.47, exact 41.9% → 46.9%; team
tricks minus bid +1.19 → +0.95, exact 26.3% → 30.7%, set 8.8% → 6.8%; points
per team-hand 19.3 → 24.4. The remaining ~1 trick of team overage is the
scoring's optimum, not sandbagging: raising from team bid B to B+1 must make
(20B+10)/(20B+19) of the time (77% at B=1, 89% at B=3).

Knob checks against the fitted model (8000-16000 games each): spread ×0.85 /
×1.15 → 50.3% / 47.7%; mean +0.15 / −0.15 → 50.0% / 46.7%; late-game
tolerance 0 / 2 / 6 / 8 against 4 → 49.6% / 50.4% / 49.8% / 46.9%, and 2
against 4 again on seeds 65 / 66 → 49.7% / 49.7% (+4.4 / +4.8 points): win
rate is flat there, 2 kept for the points. Personalities (`--exp
personalities --games 8000 --seed 51`): sharon+mary 47.5%, danny+mary 50.1%,
mike+mary 47.8%, zach+mary 48.8% (±1.1). A bid decision takes ~0.05 ms.
Zero incidents and zero exceptions in every run.

## EV follow-ups (November 2026)

Paired ("duplicate") runs: every deal set is played twice with the seats
swapped, so both pairs play the same cards; 95% CIs over deal sets.

**No-trump spread.** No-trump hands were already on the EV path, with their
own fitted card values, but they shared the trump hands' spread. Their team
tricks spread far wider (residual SD 1.10 vs 0.79 on 3-4 cards, 1.47 vs 1.13
on 11-13), so the bidder treated them as safer than they are: team set rate
13.4% on no-trump vs 6.5% on trump (Mary self-play, seed 701). Richer
no-trump features (guarded kings / queens, long suits, voids) cut the
residual by under 2%, so the fix is the spread: `fitBidModel.js` now fits
`TEAM_SD_NO_TRUMP` (by hand size) from no-trump rows and `TEAM_SD` from
trump rows only. Refit three rounds on seeds 701-724 (16000 games per round).
Against the previous tables (8000 deal sets, seed 811): no-trump team sets
14.7% → 10.4%, +0.37 ±0.35 points per no-trump hand, game win rate 50.3%
±0.3, margin +0.7 ±0.5; danny+zach (4000, seed 812) 50.2% ±0.5.


**Locked-winner floor.** `countLockedWinners` (top jokers, then trump in an
unbroken run from the HI joker) are certain tricks, but the fitted values
average the LO joker and trump A over hands without the cards above them, so
EV sometimes bid one under a lock. Mary self-play (4000 games, seed 731):
57 of 175,332 3+ card bot-hands bid below their lock (33 bidding first,
e.g. both jokers on 3 cards bid 1; 6 with the team bid below it), and 53 of
10,892 2-card hands (all partner-first trims; team bid never below). Every
one of those hands took at least its locked tricks. The floor is our own
bid when we bid first and the team bid when partner already bid (a
player-level floor there raised 2-card sets 4.84% → 5.03%, margin −0.01
±0.02, because partners' winners can share a trick). Paired runs against
the previous commit: mary 49.99% ±0.02, margin +0.01 ±0.02 (8000 deal sets,
seed 823); sharon+mike +0.04 ±0.06 (4000, seed 824); danny+zach +0.00 ±0.05
(4000, seed 825). Neutral, as a 0.02%-of-hands change must be; kept so that
a bot never visibly bids under cards that cannot lose.

**2-card hands on the EV path.** The old 2-card rules (count jokers and trump
Q+, trim under a partner's bid) were very cautious: team set 2.1%, but team
overtricks +0.40 on a 2-trick hand, and many all-zero tables that ended in a
redeal or a bore. `EV_MIN_HAND_SIZE` is now 2 (fitted group `XS`); 1-card
hands keep the rules (every kept 1-card deal has a bore on the table, so
there is nothing to fit), as does any hand with a bore out. Bore logic is
unchanged; 2-card bores fall from 10.2% to 5.2% of bot-hands (success
83.4% → 83.2%) because numeric bids now come earlier and fewer tables reach
the all-zero spots where bores fire. Mary self-play (seed 791): 2-card team
overtricks +0.40 → +0.18, team set 2.1% → 9.3%. Paired runs against the
previous commit, tables refit three rounds (seeds 761-784): mary 50.6% ±0.3,
margin +2.1 ±0.5 per game (8000 deal sets, seed 841; +0.9 ±0.2 per 2-card
hand); danny+zach 51.1% ±0.5, +3.1 ±0.6 (4000, seed 842); sharon+mike
50.7% ±0.5, +2.1 ±0.7 (4000, seed 843). The whole follow-up branch against
`bots/bidcal-ev`: mary 51.3% ±0.4, +2.5 ±0.5 (8000, seed 851); danny+zach
51.2% ±0.5, +3.0 ±0.8 (4000, seed 852). Legacy benchmark (`--exp legacy
--games 8000 --seed 14`): 79.5% / 78.2%. Personalities (`--exp personalities
--games 8000 --seed 51`): sharon+mary 46.9%, danny+mary 50.2%, mike+mary
47.1%, zach+mary 47.6% (±1.1). Zero incidents and exceptions throughout.

Refit recipe unchanged (2-card rows are now included automatically).

## Play inference (November 2026)

A counterfactual study of the EV-bidding bots (every alternative card forced
once at every decision, the hand replayed by the bots; double-dummy values
on small hands) put the play leaks in ruffs and mid-hand leads: void bots
ruffed with their highest trump from 2nd and 3rd seat, never led trump
except the HI joker, and treated a void as a ruff threat (or a partner
ruff) after its owner had run out of trump. Bores, discards, over-trumps,
partner overtakes, 4th-seat play and opening leads showed no recoverable
gain.

`buildCardView` (BotStrategy.js) replays the card memory into: unseen
cards per suit, voids, who is out of trump, and a cap on each player's
highest remaining trump (certain: a failed trump follow, the card an
opponent had to play under a HI-joker lead; soft: a void player who
discarded instead of ruffing or over-ruffing an opponent's winner).
`PLAY_TUNING` holds one switch per rule:

- ruffs: 2nd seat the lowest winning trump (and a loser instead of a lone
  HI joker); 3rd seat low unless the opponent behind may over-ruff; a low
  ruff on partner's shaky (J or lower) winner;
- leads: a boss trump below the HI joker first (including one neither
  opponent can beat given the caps); the lowest of 3+ trump with no boss
  among them; neither once both opponents are out of trump; cash a safe
  boss off-suit card at normal effort; a void counts only while its owner
  has trump; avoid suits an opponent led.

Paired runs (each deal set played twice with the seats swapped, 95% CIs
over deal sets, harness outside the repo), tuned on seeds 101-109 and
reported on held-out seeds:

| Matchup (8000 deal sets each) | Seed | Win rate | Margin per game |
|---|---|---|---|
| ruffs + card view vs `origin/main` d93b08a (mary) | 301 | 56.1% ±0.4 | +19.4 ±0.7 |
| + lead rules vs ruffs only (mary) | 302 | 52.5% ±0.4 | +8.7 ±0.8 |
| + refit `bidModel` vs before the refit (mary) | 303 | 50.1% ±0.4 | +2.2 ±0.6 |
| all vs `origin/main` (mary) | 304 | 56.7% ±0.5 | +25.5 ±1.0 |
| all vs `origin/main` (danny+zach, each side) | 305 | 56.0% ±0.5 | +21.8 ±1.0 |
| all vs `origin/main` (sharon+mike, each side) | 306 | 55.9% ±0.5 | +21.3 ±1.1 |
| sharon / danny / mike / zach pair vs its own `origin/main` pair | 307-310 | 54.9% / 54.2% / 58.3% / 57.1% (±0.6) | +15.3 / +16.3 / +34.2 / +25.4 |
| sharon / danny / mike + mary vs mary + mary (all new) | 311 | 47.2% / 48.8% / 47.4% (±0.4) | −4.2 / −3.9 / −9.8 |

Mary vs `origin/main` (seed 304): tricks per team-hand 3.55 vs 3.33, team
set rate 6.9% vs 10.3%. Danny gains least: his flashy ruffs still spend
the highest trump by design, so with Mary he reads 48.8% (50.2% before).
0 illegal plays, 0 exceptions and 0 winnable 4th-seat tricks shed in every
run.

Each switch off against all on (Mary self-play, 8000 deal sets, seed 105,
points per game): soft trump-out +0.81 ±0.18, void-needs-trump lead rules
+2.13 ±0.28, opponent-led penalty +1.10 ±0.54, capped boss trump +0.56
±0.26, shaky = J rather than Q +0.36 ±0.15, lone-HI hold +0.39 ±0.14,
cash boss off-suit +0.54 ±0.64 (kept: +2.0 ±0.5 on its own in the study).
Tried and dropped (within noise or negative): ducking a winner the
opponent behind will ruff, leading low rather than an honor into a ruff,
holding the HI joker lead once opponents are out of trump, treating
partner's winner as safe from a void opponent with no trump, a bonus for
suits partner led, weighting suits by unseen cards, counting a suit with
no unseen cards as a void, picking the cheapest uncapped trump at 2nd seat
against a void opponent, low-trump leads from 2 or 4+ trump only or by
trump ratio.

`bidModel.js` was refit on the new play (three rounds, seeds 901-912).
Play never sheds a winnable 4th-seat trick (0 in every run). A play
decision takes about 10 µs (p99 under 0.1 ms).

Repo harness after the change: legacy benchmark (`--exp legacy --games 8000
--seed 14`) 82.6% / 82.0% (79.5% / 78.2% before); personalities (`--exp
personalities --games 8000 --seed 51`) sharon+mary 47.7%, danny+mary 49.0%,
mike+mary 47.2%, zach+mary 46.8% (±1.1).

## Play search (November 2026)

Card play with 7 cards or fewer in hand is searched (`../playSearch.js`):
the bot samples 64 deals of the unseen cards, solves each exactly with all
hands open, and plays the card with the best average hand score (own points
minus the opponents' under the real contract). The rule-based card stands
on an exact tie, above 7 cards (but see "Play-outs" for the 12- and 13-card
hands), and when the bot has not seen the whole hand. Last to play, only
winners are considered when the trick can be won.

Sampled deals respect shown voids, the forced play under a HI-joker lead, a
last seat that lost a trick (it held nothing that would have won it), the
lowest-card reads ("Lowest-card reads" below), and the bids: 5x the deals are
drawn and the ones whose hands fit what their owners bid (`estimateOwnTricks`
within about 0.6 of bid + 0.4) are kept.

Measured with a paired harness (each deal set played twice with the seats
swapped, deals a pure function of seed/game/hand/redeal; ± is a 95% CI over
deal sets). Every run: 0 illegal plays, 0 exceptions, and no lost last-seat
trick that a legal card would have won.

| Comparison (Mary pair unless named) | Deal sets, seed | Win rate | Margin per game |
|---|---|---|---|
| search vs origin/main d93b08a | 8000, 424242 | 61.6% ±0.50 | +39.5 ±1.0 |
| core only (uniform deals) vs main | 4000, 424242 | 59.8% ±0.71 | +33.6 ±1.3 |
| + bid fit vs core | 4000, 424242 | 51.6% ±0.63 | +5.2 ±1.2 |
| + last-seat inference vs bid fit | 4000, 424242 | 50.2% ±0.29 | +0.85 ±0.49 |
| sharon pair vs its main version | 2000, 515151 | 61.8% ±1.0 | +32.9 ±1.6 |
| danny pair vs its main version | 2000, 515151 | 64.7% ±1.1 | +50.8 ±2.2 |
| mike pair vs its main version | 2000, 515151 | 64.1% ±1.1 | +52.9 ±2.7 |
| zach pair vs its main version | 2000, 515151 | 62.8% ±1.0 | +40.7 ±2.0 |

Against main the searching pair takes 3.59 tricks per hand to 3.29 and is
set on 6.9% of hands to main's 11.9%.

What was tried on the way (2000 deal sets each, seed 101, margin vs main):
- Scope (first version, 24 deals): 5 cards +19.7, 6 cards +23.1 to +23.3,
  7 cards +24.2 to +24.8. 8 cards added nothing inside the node budget.
- Leaving the rule card only for a clear gain lost points: no threshold
  +26.4, half a point and one standard error +23.1, one point and two
  standard errors +10.9. The search is trusted outright.
- Deals per decision: 12 +26.7, 24 +31.2, 40 +34.1, 64 +35.6 (with the bid
  fit). Drawing 5x instead of 3x candidates: +38.6. Node budget 200k instead
  of 100k: +40.5.
- Bid-fit tolerance, at 24 deals: none +28.2, 1.2 tricks +29.6, 0.8 +31.2,
  0.5 +32.3. At 64 deals 0.45 and 0.6 tie (+38.4, +38.6).
- Solver: canonical (rank-free) transposition keys cut nodes 2.6x on 7-card
  deals, sure-trick bounds another 1.5x; a best-lead move from the table and
  boss-first lead ordering did nothing and were dropped.

Cost. A decision is deterministic (seeded from the position, limited by
solver nodes, never by time). Per searched decision on an M-series laptop
core: p50 1.5 ms, p99 10 ms, mean about 3 ms; the hard stop (300,000
nodes) works out to about 13 ms. A full game is about 45 searched decisions
per bot. Sims are slower for it: a Mary-vs-Mary game takes about 0.5 s of CPU
instead of a few milliseconds, so `npm run sim -- --games 500` took 35
minutes here (one process, machine busy) and the refit recipe above is about
2 CPU-hours per 16000-game round (run seeds in parallel processes and
concatenate the records). That run (seed 1): mary vs legacy mary 85.8%,
vs legacy danny+zach 85.0% (±3.1; 79.5% / 78.2% before the search);
sharon+mary 45.7%, danny+mary 47.7%, mike+mary 46.1%, zach+mary 47.9%
against mary+mary (±4.4); 0 incidents, 0 exceptions. Paired, 2000 deal sets
(seed 616161, search on both sides): sharon+mary 49.3% ±0.8, danny+mary
49.4% ±0.7, mike+mary 47.2% ±0.7, where the bidding follow-ups measured
48.0%, 49.9% and 47.4%: the personalities sit where they did.

Recordings. The wire golden and the iOS event logs change with any play
change (re-record as for bidding). Tests whose point is a situation the
current bots no longer happen to produce in events-bots-s12 (an over-trump
of seat 1: web `overTrumpEffect`, `overTrumpPartner`; a B + 2B hand: web
`seatPipsRejoin`, `seatPipsSpectator`, iOS `SeatPipsTests`) read the game as
recorded before the play changes, kept by hand in
`iOSClient/BABOnlineTests/Fixtures/kept/kept-bots-s12.json` (see "Combined
play" below).

Bid tables after the play change. With all four seats searching, defence is
sharper and the team trick spread is wider (fitted `TEAM_SD` on 13 cards
1.10 -> 1.28), so teams are set more often than the tables expect: 10.4% of
team-hands in search self-play against 8.1% in main self-play (1000 deal
sets, seed 717171; team bids and overtricks are the same, 2.83 and +0.97).
A two-round refit on 6000 games per round (seeds 901-905, then 911-915)
against the unrefit tables, search on both sides: round 1 49.9% ±0.9,
+3.2 ±1.5 points per game (2000 deal sets, seed 828); round 2 51.1% ±0.7,
+2.4 ±1.2 (3000, seed 829), sets 9.7% against 10.4%. It also flipped a
Danny regression test (a worthless 2-card hand bid 1), which is what a fit
on a third of the usual data does at the margins, so the refit is NOT in
this change: run the full 16000-game, three-round recipe once the play
changes are settled.

## Combined play (November 2026)

The play-inference rules and the play search were built separately and are
combined here: the card view and its rules pick the card above 7 cards in
hand (and are the search's tie-break below), the search picks it from 7
cards down, and `bidModel.js` is the refit made on the play-inference bots.
Three things were settled on the combination:

- **Danny's flashy ruff** now sits below the low-ruff rules (he still plays
  the very top trump where the ruff has to be high). Left above them he kept
  the old high-ruff leak and drifted about 1.8 win points against Mary.
- **`holdLoneHiRuff` is off.** Holding a lone HI joker back at 2nd seat
  declines a trick that can be won; with the endings searched it was worth
  +0.09 ±0.07 points a game (4000 deal sets, seed 880101), and it made
  partner's soft out-of-trump read wrong about 4% of the time.
- **`ruffForPartnerNoTrump` is off.** In no-trump the low ruff on partner's
  shaky winner spends a joker: +0.04 ±0.04 with it off (4000, seed 880102).

The refit tables earn more next to the search than they did alone: 50.7%
±0.6, +3.3 ±1.1 against the same play on main's tables (4000, seed 880103),
team sets 9.8% against 10.5%. They were fitted on rule-only play; the refit
on the combined play is "Refit on the combined play" below.

Paired harness as above (deal sets played twice, seats swapped, ± 95% CI
over deal sets; a different deal hash and seeds from every earlier run).
Every run: 0 illegal plays, 0 exceptions, 0 errors inside the search
(`SEARCH.errors`; `simulate.js` reports it as `searchErrorCount`, and the
server logs a rate-limited warning for it), and no lost last-seat trick that a legal card would have won, before or after
the contract was made (over 2.5 million lost last-seat tricks checked on
the combined side).

| Comparison (Mary pair unless named) | Deal sets, seed | Win rate | Margin per game |
|---|---|---|---|
| combined vs origin/main | 8000, 990101 | 62.05% ±0.54 | +43.7 ±1.1 |
| combined vs main, danny+zach | 4000, 990102 | 62.59% ±0.77 | +43.2 ±1.5 |
| combined vs main, sharon+mike | 4000, 990106 | 62.98% ±0.77 | +46.2 ±1.7 |
| combined vs the play search alone | 8000, 990103 | 51.24% ±0.47 | +7.6 ±0.9 |
| combined vs the play inference alone | 8000, 990104 | 55.86% ±0.46 | +19.9 ±0.9 |
| combined vs the play-leak fixes alone | 8000, 990105 | 57.40% ±0.51 | +27.1 ±1.0 |
| sharon+mary vs mary+mary, all combined | 2000, 990111 | 48.65% ±0.76 | -0.3 ±1.2 |
| danny+mary vs mary+mary | 2000, 990112 | 50.06% ±0.65 | +0.7 ±1.0 |
| mike+mary vs mary+mary | 2000, 990113 | 47.55% ±0.69 | -9.5 ±1.3 |
| zach+mary vs mary+mary (partner history recorded) | 2000, 990114 | 48.08% ±0.70 | -3.8 ±1.1 |

The personalities sit where they did on main (47.8%, 50.0%, 47.4%, 48.0%).
Against main the combined pair takes 1.83 tricks per player-hand to 1.67 and
is set on 6.2% of team-hands to main's 12.2%. Every hand size from 2 cards
up gains (2 cards +0.18 ±0.12 points per game, 13 cards +8.9 ±0.5);
no-trump hands +2.6 ±0.3; hands with a bore on the table are flat.

Self-play calibration (2000 deal sets, seed 990120): team set rate 9.7%
(main 7.6%, search alone 10.2%), player tricks minus bid +0.47, exact bids
44.9%, bores 4.8% of hands and 85% made. All-bot tables see more sets than
on main because both sides defend better.

Cost per searched decision, one process on a quiet M-series laptop: p50
1.3 ms, p90 8.4 ms, p99 9.7 ms, max 23 ms (51,000 decisions); decisions
above 7 cards p99 0.04 ms. `npm run sim -- --games 500` (seed 1001): 0
incidents, 0 exceptions; mary vs legacy mary 84.4%, vs legacy danny+zach
85.6% (±3.1).

Recordings. The combined bots bore on no hand of events-bots-s12 and no
longer over-trump seat 1 there, so the tests that need a B + 2B hand or an
over-trump read `iOSClient/BABOnlineTests/Fixtures/kept/kept-bots-s12.json`
(that game as recorded before the play changes; `replay.loadKeptRecording`
on the web, `FixtureLoader.keptBots` on iOS). `npm run ios:fixtures` never
rewrites it. The pacing pins did not move (legacy 592.7 s).

### Last-seat read: a read, not a rule

The search read a last seat that lost a trick as holding nothing that
would have won it, and kept that cap for the rest of the hand. Nothing
forces a void last seat to ruff, so a player who declines one ruff and ruffs
later was still dealt no trump. The read is now kept apart from the rules
(voids, HI-joker forced plays): any later card above it lifts that player's
reads and the player is not read again that hand, and when the reads leave
a hand too few cards, or let fewer than `minSamples` deals through, the
deals come from the rules alone (before, the search gave up and the rule
card stood).

Paired harness as above (deal sets played twice, seats swapped, ± 95% CI
over deal sets). "Duckers": the opposing pair (main's bots), last to play,
void in a side-suit lead with an opponent winning, declines a winning ruff
25% of the time and throws its lowest side card (3,600 ducks in 2000 deal
sets). The gain is the per-deal-set difference between the new pair and
main's pair against the same duckers on the same deals.

| Comparison | Deal sets, seed | Win rate | Margin per game |
|---|---|---|---|
| new vs main, Mary pair | 4000, 31337 | 50.00% ±0 | 0.0 ±0 (every set identical) |
| gain against 25% duckers, Mary pair | 2000, 4242 | +0.16 ±0.17 points | +0.45 ±0.33 |
| soft read instead (deals that break a read kept at weight 0.2) vs main | 4000, 31337 | 49.93% ±0.30 | -0.38 ±0.47 |
| soft read, gain against 25% duckers | 2000, 4242 | +0.35 ±0.49 points | +0.47 ±0.81 |

The bots never break a read in the Mary pair games (no decision changed in
8000 games), so the lift costs nothing there; against duckers it changed
the result of 226 of the 2000 deal sets. The soft read moved 0.8% of the
searched decisions against bots that do play by the read, for no more gain
against duckers, so it is not used. 0 illegal plays, 0 exceptions, 0 search
errors in every run.

### Lowest-card reads

A card that follows suit without taking the trick is nearly always its
player's lowest of the suit: 99.7% of the time for the bots, 99.3% for people
(137 real games). So the sampled hand of that player holds nothing below it.
From the 3rd seat on, under an opponent's winning card of the suit, it also
holds nothing above the winner; a 2nd seat may duck, so it gets the floor only.
A king under an opponent's ace is then a void. Trump and partner are read too;
the opponents of a HI-joker lead, who must play their highest trump, are not. A
player who shows a card outside its window is not read again that hand.

`SEARCH.lowestCardInference` turns it on or off; nine sampled deals in ten
(`LOWEST_CARD_TRUST`) honour the reads and the rest ignore them. Among four
Marys that equals reads that always bind (-0.0 ±1.2 points a game). Beside
players fitted on the real games it gains +2.8 ±1.4 points a game over three
seatings, where binding reads gain +1.9.

One Mary with such a player as partner against two of them, search only, the
reads against without on the same deals:

| Players | Deal sets, seed | Win rate | Margin per game |
|---|---|---|---|
| typical | 2000, 91002 | +0.7 ±0.9 points | +2.6 ±1.8 |
| strong | 2000, 91003 | +0.6 ±0.9 points | +2.7 ±1.8 |
| loose | 2000, 91004 | -0.1 ±0.9 points | +0.8 ±1.8 |
| all three | 6000 | +0.4 ±0.5 points | +2.0 ±1.0 |

So no gain is shown beside the loosest players. (Strong and loose were planned
at 1000 deal sets and doubled after a look; at the planned sizes all three
together give +1.5 ±1.3.)

Paired harness as above, with the reads against without:

| Comparison (Mary pair) | Deal sets, seed | Win rate | Margin per game |
|---|---|---|---|
| search only | 2000, 95011 | 50.8% ±0.8 | +4.4 ±1.5 |
| with the play-outs, as seated live | 1200, 91001 | 51.6% ±1.1 | +4.3 ±2.0 |
| the same, other deals | 600, 95012 | 50.3% ±1.6 | +3.4 ±3.0 |

The search only: as a void in the rule card's own card view the read adds
nothing measurable (+0.3 ±0.5), and in the play-outs' deals none either (13
cards -0.9 ±1.0, 12 cards -0.4 ±1.0 a hand), so both go without. Reading only
the voids it proves gains about half as much. The search takes the same time
with it: 7 cards held, mean 8.6 ms a decision both ways. `bidModel.js` is not
refitted for it.

## Refit on the combined play (November 2026)

`bidModel.js` refit by the recipe above on the combined play (card view +
endgame search, last-seat read as above): three rounds of 16000 Mary
self-play games, each fitted on records from the previous round's tables.
Each round ran as 8 processes split by seed (`simulate.js --exp baseline
--games 2000 --seed S --records part.jsonl`), the parts concatenated into
one file for `fitBidModel.js`:

| Round | Records played with | Seeds |
|---|---|---|
| 1 | the tables fitted on the play-inference bots | 921-928 |
| 2 | round 1 | 929-936 |
| 3 | round 2 | 937-944 |
| (calibration only) | round 3 | 945-952 |

Paired runs, Mary pair, each table set against the one before (deal sets
played twice with the seats swapped, ± 95% CI over deal sets):

| Comparison | Deal sets, seed | Win rate | Margin per game |
|---|---|---|---|
| round 1 vs the previous tables | 4000, 9201 | 49.93% ±0.46 | +0.73 ±0.75 |
| round 2 vs round 1 | 4000, 9202 | 49.78% ±0.42 | +0.14 ±0.63 |
| round 3 vs round 2 | 4000, 9203 | 49.96% ±0.38 | +0.27 ±0.57 |
| round 3 vs the previous tables | 4000, 9204 | 49.97% ±0.49 | +0.33 ±0.81 |
| probe, not kept: round 3 with the team spread x1.15 vs round 3 | 4000, 9205 | 47.73% ±0.57 | -2.93 ±0.84 |

No round is worse than the one before; all are even on points, and round 3
is kept. Every run: 0 illegal plays, 0 invalid bids (`rules.isValidBid`), 0
exceptions, 0 search errors; the 32 record runs had 0 incidents.

Calibration, Mary self-play, 16000 games per row (8000 for the probe), from
the records (all hand sizes; team set = share of a player's team-hands that
were set, as `simulate.js` counts `teamSetRate`; ±0.06 binomial, a little
wider in fact since a game's hands are not independent):

| Tables | Seeds | Team set | trump / no-trump | Player tricks − bid | Exact bids | Bores | Bores made |
|---|---|---|---|---|---|---|---|
| d93b08a (main before the search: its play and tables) | 921-928 | 7.94% | 7.82% / 11.10% | +0.452 | 46.3% | 3.64% | 84.0% |
| previous (play-inference fit) | 921-928 | 10.15% | 9.99% / 14.26% | +0.465 | 45.3% | 3.64% | 84.4% |
| round 1 | 929-936 | 9.67% | 9.55% / 12.69% | +0.479 | 45.0% | 3.61% | 83.7% |
| round 2 | 937-944 | 9.73% | 9.61% / 12.72% | +0.476 | 44.9% | 3.61% | 84.2% |
| round 3 (kept) | 945-952 | 9.71% | 9.58% / 12.99% | +0.475 | 44.8% | 3.61% | 84.1% |
| probe: round 3, spread x1.15 | 961-968 | 8.43% | 8.29% / 12.06% | +0.543 | 43.1% | 3.63% | 84.4% |

(The 9.7% and 7.6% in "Combined play" are the paired harness's self-play on
other deals; `simulate.js` reads the same tables at 10.15% and 7.94%.)

What moved: the spread of team tricks the fit sees is wider with both sides
searching (`TEAM_SD`, first to bid: 4 cards 0.84 -> 0.87, 7 cards 1.05 ->
1.11, 10 cards 1.18 -> 1.24, 13 cards 1.27 -> 1.32; no-trump on 13 cards
1.62 -> 1.79) and a partner who bid first wins more over the bid (13 cards
+0.86 -> +0.99). Round 1 takes the set rate from 10.15% to 9.7% (no-trump
14.3% -> 12.7%); rounds 2 and 3 hold it there, so the tables have settled.

The rest of the gap to main's 7.9% is not miscalibration. The bidder picks
the best expected score under the fitted spread, and the spread is wider
because both sides now defend with the search; forcing more caution (the
probe: every team spread x1.15) does bring sets down to 8.4%, and costs 2.9
points a game and 2.3 win points. All-bot tables are set more often than on
main because sets are worth risking there.

Bidding checks: every personality's bid passes `rules.isValidBid` (130,000
random spots, 1-13 cards, earlier bids random and legal, bores included),
and the bot tests (`server/game/bot`, the personality and bid tests among
them) pass unchanged; none was relaxed. The wire golden and the iOS event
logs were re-recorded; all five live recordings change (bids and the play
that follows), `kept/kept-bots-s12.json` is untouched, and the static
fixture expectations still hold (s14 seat1-rejoin is a PLAYING 4-card
snapshot with 3 cards in hand, s21's seat-3 bid turn follows B, 1, 2B,
over-trump, reject and rejoin counts unchanged). `pacingBudget.test.js`
repinned botPlay:afterBidding (standard 7.8 -> 8.5 s, solo 5.0 -> 5.5 s):
the new bids move which seat leads after bidding, and a bot leads a little
more often; no delay changed.

Personalities, paired on the same deals with each table set (2000 deal sets,
seed 9206, personality + Mary vs Mary + Mary): danny+mary 49.93% ±0.64 with
the previous tables, 50.29% ±0.68 with round 3 (difference +0.36 ±0.82 win
points, -0.13 ±1.16 margin); zach+mary 48.00% ±0.69 -> 47.51% ±0.72 (-0.49
±0.81, -0.14 ±1.09). `npm run sim -- --games 500` (seed 1001, 25 minutes in
one process): 0 incidents, 0 exceptions, 0 search errors; mary vs legacy mary
83.1%, vs legacy danny+zach 85.5% (±3.3; 84.4% / 85.6% before); sharon+mary
48.0%, danny+mary 45.9%, mike+mary 48.5%, zach+mary 45.2% against mary+mary
(±4.4; the paired runs above are the precise read for Danny and Zach).

## Play-outs (December 2026)

On the 12- and 13-card hands, above 7 cards held, the bot plays each legal
card out on 24 sampled deals with rule-based Mary in all four seats
(`../playOut.js`) and takes the best average hand score when it beats the rule
card by 1.5 standard errors of the paired difference. `deep:` specs play it.

The idea, on single hands (same deal played twice with the pairs swapped,
bids the same, Mary in every seat; points per hand for the pair, ± is 95%):

| Hand | Deals | Gain |
|---|---|---|
| 13 cards | 4000 | +1.30 ±0.49 |
| 12 cards | 4000 | +0.83 ±0.42 |
| 11 cards | 4000 | +0.31 ±0.41 |
| 10 cards | 3000 | +0.07 ±0.35 |
| 9 cards | 3000 | +0.06 ±0.26 |
| 8 cards | 3000 | +0.02 ±0.17 |

1600 whole games with it on both big hands: +2.7 ±1.1 points and +1.0 ±0.5
percentage points of wins a game.

The code as shipped (the search's own sampler and bid fit), fresh seeds: 13
cards +1.54 ±0.47, 12 cards +0.57 ±0.39 (4000 deals each). 48 sampled deals in
place of 24: +1.98 ±0.54 on 13 cards (3000 deals), not clearly better for twice
the time.

Tried and dropped: only the first three tricks (-0.17 ±0.68 on 13 cards) or
only the later ones (+0.31 ±0.62); finishing each play-out with the exact
solver (+1.63 ±1.04, slower, no better than the rules); win chance in place of
points on the last hand (no better). Exact search at 8 cards: +0.01 ±0.23 at
the shipped node budget, +0.25 ±0.33 at twenty times it.

Cost: about 30 ms a decision on an idle laptop core, 100 ms at p99, 130 ms at
worst; opening leads cost the most. Eight bot games at once on the server's
own timers, two workers: 352 of 352 play-outs ready inside the bots' ordinary
think time, longest event-loop delay 26 ms. `bidModel.js` is not refitted for
it.

## Beside a person (December 2026)

`PARTNER_OVER` is what a bot partner wins beyond its bid. In 137 recorded games
a person who bid before their partner won 0.45 ±0.04 more than they bid, where
the table says 0.69 (1,868 bids). `personPartnerOver` in `BotStrategy.js` holds
the people's own figures by hand size (0.21 on 3-4 cards, 0.42 on 5-7, 0.49 on
8-10, 0.66 on 11-13; fitted on 94 of the games, both bidding orders together).
Mary uses it when her partner is a person who has already bid. The 2-card hand
keeps the bot table: its 0.14 is lower than the people's 0.21, and the runs
below, which used 0.21 there, leaned negative on it.

Measured in search mode with players fitted to the recorded games in the
people's seats, points a game for the team of one Mary and one person. "Same
cards as Mary" gives the simulated people a person's bids and Mary's card play:
real people play somewhere between the two columns.

| Opponents | Deal sets, seed | Fitted people | Same cards as Mary |
| --- | --- | --- | --- |
| two Marys | 1200, 7501 | +4.1 ±1.4 | +2.9 ±1.4 |
| a Mary and a person | 1600, 7601 | +2.5 ±1.1 | +2.7 ±1.1 |
| two people | 1200, 7501 | -1.1 ±1.2 | +1.2 ±1.5 |

Against two people nothing is gained, so there the bot table stands. The win
rate moves by less than a point at every table (none distinguishable from
zero): the gain is in fewer sets, about one hand in a hundred.

What was tried and left out: the people's figure for a partner who bids after
us (no gain), and bidding a quarter trick higher against people on big hands.
The second gained 9 points a game against the fitted people and nothing against
those with Mary's card play, so it only punished the model's weak play.

## Skill rating (December 2026)

`server/game/rating/` grades each bid and card a player chose against what
Mary would have done (`docs/claude/server-records.md`, Skill rating).
`server/game/rating/sim/ratingCheck.js` tests it on bots whose real strength
can be measured: one in seat 1 with three Marys, against a fourth Mary on the
same cards.

Wins per 100 games against that Mary (± is 95%):

| Seat 1 plays as | Really | Graded |
|---|---|---|
| `legacy` | -20.3 ±2.0 (2000 games) | -18.3 ±1.6 (300) |
| `overbid` (one too many on half the hands) | -11.4 ±1.9 (2000) | -12.2 ±1.1 (400) |
| `underbid` (one too few on half the hands) | -7.4 ±1.7 (2000) | -7.0 ±0.7 (400) |
| `sloppy:0.2` (a random legal card one time in five) | -5.5 ±0.7 (8000) | -7.4 ±0.7 (600) |
| `mike` | -2.4 ±1.2 (2000) | -3.7 ±0.8 (200) |
| `sharon` | -1.8 ±1.2 (2000) | -2.2 ±0.7 (200) |
| `danny` | 0.0 ±1.1 (2000) | -1.1 ±0.7 (200) |
| `mary` | 0 | -0.5 ±0.3 (600) |

The `mary` row is the offset of the test itself: "really" is against Mary
without her play-outs, the grader's Mary has them. Past it the grader is
about 1.4 ±1.0 too harsh on random mistakes (10 rating points), inside the
error shown with a rating. One win in 100 is 7 rating points near 1500.

A weak partner (`--partner`, 2026-12-19): "really" is now against Mary beside
the same partner, on the same cards (2000 games), "graded" is over 400.
Beside these partners Mary's team wins 30, 31 and 35 games in 100, not 50.

| Seat 1 | beside Mary: really, graded | beside `legacy` | beside `overbid:1` (always one too many) | beside `sloppy:0.5` |
|---|---|---|---|---|
| `mary` | 0, -0.5 | 0, -0.5 | 0, -0.5 | 0, -0.4 |
| `legacy` | -20.3, -18.1 | -15.2, -17.4 | -8.7, -12.8 | -16.2, -17.0 |
| `sloppy:0.2` | -4.3, -7.1 | -4.3, -6.7 | -8.2, -9.5 | -4.8, -7.3 |
| `overbid` | -11.4, -12.2 | -3.8, -9.7 | -17.5, -11.8 | -12.3, -10.1 |

(± about 2.0 really, 1.4 graded.) The partner moves a grade by 2.5 wins in 100
or less, but for `legacy` beside the overbidder (5.3), where its low bids
really do help. The grader expects a sound partner, so it misses part of how
two styles fit: two overbidders are graded too kindly, an overbidder beside
the cautious `legacy` too harshly, each by about 6.

Adapting pays: `wary` (one less than Mary once its partner has bid) beside
`overbid:1` really wins 5.6 ±0.8 more games in 100 than Mary (8000 games) and
is graded +3.4 ±0.8 (600), above 1500. The same habit beside a Mary really
costs 10.7 ±1.2 (4000) and is graded -7.5 ±0.8 (400).

On 34 real games, graded twice with different sampled deals: correlation of a
seat's grades 0.67 with 24 deals, 0.90 with 96 (shipped). A soft last hand
(`WIN_SPREAD[13]` 20, where the truth is a step) cuts the spread of a game's
grade from 0.146 to 0.130.

`spread` fits `WIN_SPREAD` for the other hands (2000 games between Marys).
