# Back Alley Bridge — Strategy Guide

This guide describes optimal strategy for Back Alley Bridge, intended as a reference for both human players and the Mary bot implementation. It covers bidding, card play, and the strategic reasoning behind each decision.

Strategy claims here are validated empirically: `npm run sim` plays the real bot code through thousands of full games against a frozen benchmark (see `server/game/bot/sim/README.md`). This edition of the guide was rewritten after a ~250,000-game tuning campaign (June 2026), and several pieces of received wisdom from earlier editions did not survive contact with the data. Where intuition and measurement disagreed, the measurements won — those reversals are called out inline and collected at the end.

## Core Principle: The Set Penalty Asymmetry

The single most important strategic fact in Back Alley Bridge is the scoring asymmetry:

- **Making your bid** of 3 earns +30 points
- **Getting set** on a bid of 3 costs -30 points
- **Overtricks** are worth only +1 point each

Do the marginal math on raising a bid by one. If you make the higher bid, you gain +9 (a 10-point trick instead of a 1-point overtrick). If the extra trick doesn't come, you swing from roughly +20 to -30 — about **-50 points** on a bid of 2→3. That ratio means a marginal bid increase needs to succeed roughly 85% of the time just to break even.

So: **when in doubt, bid one fewer than you think you can win** — but only *one* fewer. Optimal play runs at roughly a 90% team make-rate. Below that you're donating sets; much above it you're systematically leaving 9 points per hand on the table as overtricks. Both failure modes are real:

- Tuning the bot's bids upward by about half a trick tripled its set rate and *lost* games despite "bidding closer to true strength."
- The original bot's triple-stacked conservatism (pessimistic values, floor rounding, extra first-bidder discount) made its bid only ~93% of the time — and it lost to versions of itself that simply bid more.

The equilibrium: evaluate pessimistically, round down, and **stop there**. Don't add further "safety" adjustments on top — each one double-counts uncertainty that the evaluation already priced in.

### Bid the expected value, not a rounded estimate (November 2026)

The cleaner way to say all of the above: estimate a *distribution* of team tricks and bid whatever maximizes the expected team score. Since November 2026 Mary does exactly that on hands of 2+ cards with no bore on the table (3+ at first, 2-card hands since a follow-up; 1-card hands keep simple rules; `calculateOptimalBid`, tables in `server/game/bot/bidModel.js`):

- **Own tricks** = the sum of fitted per-card values (what each card actually wins in bot play, by hand-size group), shifted down by numeric opponent bids already made.
- **Partner** = partner's bid plus partner's typical overtricks when they bid first; when they bid after us, an average over what a second-of-team partner usually adds. The team bid is what scores, so a known partner bid moves the break-even: raising from team bid B to B+1 needs the extra trick about (20B+10)/(20B+19) of the time — 77% at B=1, 89% at B=3. A person who bids first takes about 0.45 overtricks a hand in recorded games, where the bots' own table expects 0.69, so beside a person who has already bid a bot counts on fewer (3+ cards, and not when both opponents are people).
- **Spread** = a normal around that mean, about 0.75 tricks wide on 3-card hands and 1.2 on 11-13.

The margin falls out of the math instead of a rounding rule: a hand with jokers and top trump (low variance) bids closer to its mean than a hand of side kings. This version beats the previous floor-rounding Mary 68% of games (16,000-game runs, two seeds) — and still wins about one trick per team-hand more than it bids. **That residual overage is correct under this scoring, not sandbagging**: a team that bids its expected tricks gets set 40-50% of the time. What players saw as sandbagging was mostly a bad trick estimate (below), which this fixed.

## Bidding: Hand-Size-Dependent Card Evaluation

Card values change dramatically based on hand size. This is the most important evaluation concept to internalize.

### Why Hand Size Matters

With 54 cards in the deck and 4 players:
- **12-card hand**: 48 of 54 cards dealt. Every player has nearly every suit. A non-trump Ace is almost guaranteed to win its trick.
- **6-card hand**: 24 cards dealt. Voids (having zero cards of a suit) become common. A non-trump King might lose to a trump card.
- **2-card hand**: Only 8 cards dealt. The chance an opponent is void in your non-trump suit is very high. Non-trump high cards are nearly worthless.
- **1-card hand**: Only trump matters. A non-trump card is essentially a zero bid.

### Large Hands (8-13 cards)

- **Non-trump Aces**: Strong — worth roughly 0.75-0.9 of a trick. Opponents almost certainly have the suit and must follow.
- **Non-trump Kings**: Moderate — worth roughly 0.4-0.55 of a trick (a little less behind your own Ace, which already wins that suit's first trick); even a side Queen is worth ~0.2. Reliable if you also hold the Ace, but risky alone since the Ace is out there and may not belong to your partner.
- **Trump cards**: Very strong when you hold many (5+). Trump length gives control over the hand.
- **Every trump card counts — far more than intuition says.** Each one ruffs a trick or forces out a bigger trump. An earlier edition valued mid trump at zero on large hands, the next at 0.15-0.25 (mid, 7-J) and 0.05-0.1 (low, 2-6); measured in actual play they are worth about **0.6 (mid) and 0.3-0.4 (low)** on 8-13 card hands, 0.65 / 0.45 on 5-7 and 0.75 / 0.5 on 3-4. That under-valuation (0.6-0.8 tricks per large hand) was the main source of the underbidding players noticed. The flip side: the jokers and the trump Ace are a little *less* sure than "near-guaranteed" (HI ≈ 1.3-1.5 counting the trick it pulls, LO ≈ 0.9, trump A/K/Q ≈ 0.75-0.85 each).
- **Voids**: Valuable in combination with trump — each void is an opportunity to trump in on that suit.
- **Single trump risk**: One lone non-joker trump in a large hand is likely to be outdrawn. Devalue it.

### Medium Hands (4-7 cards)

- **Non-trump Aces**: Worth about half a trick. Voids are common enough that someone may trump your Ace.
- **Non-trump Kings**: Risky — worth very little unless the Ace has already been played.
- **Trump cards**: Increasingly valuable; mid trump approaches a third of a trick each.
- **Voids + trump**: The combination becomes very powerful.

### Small Hands (1-3 cards)

- **Non-trump high cards**: Nearly worthless on their own.
- **Any trump card**: Valuable because so few trump are in play. On a 1-card hand, even a trump **7** wins often enough (~70%) that bidding 1 on it is profitable — and nonzero bids avoid pointless all-zero redeals. On a 2-card hand, a trump Queen or any *pair* of trump is worth a bid of 1.
- **HI/LO jokers and trump Ace**: Near-guaranteed tricks at any hand size.

### The Flipped Card Is Out of Play

The card flipped to set trump is removed from the game, and your evaluation should use that:
- **Trump Ace flipped** → your trump King is the boss trump card after the jokers. Value it like an Ace.
- **Trump King flipped** → promote your Queen the same way.
- **HI joker flipped** (no-trump hand) → your **LO joker is unbeatable**. It's the single strongest card in the game at that point; bid and bore accordingly.

### No-Trump Hands (Joker Flipped)

When a joker is flipped, there is no trump suit — but **the other joker is still trump**, a one-card ruffing threat that most players forget:
- **Non-trump Aces become very strong** (~1.3 tricks); Kings moderate (~0.7).
- An Ace is only truly safe once the live joker is accounted for — a player void in your suit can still ruff you with it.
- Voids are nearly worthless to you unless you hold the live joker.
- On small NT hands, count sure winners directly: jokers and Aces are near-certain tricks (an A-A 2-card NT hand is a bid of 2, and a bore candidate as dealer).

## Bidding: Reading Other Players' Bids

### Bid Order Position

- **A seat that hasn't bid yet is NOT a zero bid — it's no information at all.** Several bore rules below key off "everyone signaled weakness"; that signal only exists for bids you have actually seen. The original bot treated unbid seats as zeros and bored as first bidder on garbage.
- **First bidder**: has the least information, but should *not* take an extra discount for it. A pessimistic evaluation plus floor rounding already prices in the uncertainty; a further flat -1 was measured to cost about 1.2% win rate. This is the guide's most counterintuitive reversal: more conservatism is not free.
- **Dealer (last)**: has full information. The "weak field" bore cases below are only fully confirmed from this seat.

### What Bids Tell You

- **Everyone bids 0**: all hands are weak — the key bore signal.
- **Opponents bid high**: be more conservative; the tricks you counted may be taken.
- **Partner bid high**: your team's combined bid can never usefully exceed the hand size — cap your bid at `handSize - partnerBid`. (And re-check the cap after any adjustment; the original bot applied personality tweaks *after* the cap and occasionally bid its team into mathematically unmakeable contracts.)
- **An opponent bored**: cap your own bid at 1. Either they sweep (you're set regardless of what you bid) or you take a trick and set them — your own bid only adds risk. Defense happens in the play, not the auction.

## Bore Strategy

Bore is a double-or-nothing bet to win ALL tricks. It's most valuable on **small hands**: a 2-card bore is worth 40 points against 20 for a plain bid of 2 — same requirement, double the reward — while a 12-card bore needs an extraordinary hand to be anything but a donation. Because a plain small-hand bid only earns about +10 to +20, **a small bore stays profitable down to roughly a 60–65% chance of sweeping**. Boring only on near-certainties (the old bot: ~1.5% of hands, ~91% success) leaves most of the profitable bores on the table.

### Small hands (1–5 cards): estimate the sweep, then decide

The bot estimates P(sweep) assuming it holds the opening lead (a bore is the highest bid, so it does):
- **All-trump hands** lead the HI joker first (it pulls an opponent's highest trump), then the rest top-down. They lose only if an opponent holds enough trump above yours.
- **Mixed hands** must lead their off-suit cards while trump is unbroken, into possible ruffs and higher cards. That's why HI joker + off-suit Ace on 2 cards is only ~45–58% and does *not* bore, while HI + trump King (~99.8%) bores from any seat.
- **Read the bids you've actually seen.** A 0 says "no top trump" (raises your odds); a number says "probably a top trump" (lowers them); an unbid seat says nothing.

Bore when P(sweep) ≥ 0.6. After an **opponent bid a number**, demand ≥ 0.9: their trick is usually a trump that beats yours, and the estimate is too generous there. Examples: a lone low trump bores as dealer after three 0s (~83%); a lone off-suit Ace as first bidder doesn't (~53%).

### Large Hands (10+)

Only with both jokers and 7+ trump. These are once-a-season hands. (Hands of 6–9 cards don't bore unless they're a lock.)

### Locks and counter-bores

- **A lock** — every card is a top trump (HI, LO, trump A, … with no gap, skipping the flipped card) — wins every trick whoever leads. Bore, or escalate one level over *any* bore on the table.
- **Only a lock may counter-bore an opponent.** Every sweep estimate assumes you keep the lead; an opponent's bore keeps it with them, and a later seat can always escalate and take it. Measured: every non-lock counter-bore lost 20–80 points per hand.

### Supporting partner's bore (2B/3B/4B)

- **1 card: always escalate partner's bore, whatever you hold.** A 1-card bore is ~99% to sweep and your card can only help (worth ~1 point of win rate in sim).
- **2–4 cards:** escalate holding at least half your cards in trump; on 2 cards, also with an off-suit Ace (no off-suit King).
- If an opponent also bored, escalate only holding the unbeatable card yourself (HI joker, or LO when HI was flipped).
- **Never skip or repeat a level**: 'B' only when no bore is out, otherwise exactly one level above the highest bore on the table. The server rejects skipped and repeated levels (`rules.isValidBid`).

## Playing the Contract

Card play must know the contract state — the bids, the tricks taken so far, and any bores. Three regimes:

- **Every trick matters** (your team bored; your remaining bid equals the remaining tricks; an opponent bore is still alive; or setting the opponents requires winning out and is genuinely within reach): play raw strength. Lead the HI joker, then boss trump, then established winners. Overtake even your partner's wins if they could be beaten, and trump in to secure tricks you'd otherwise concede. One trick taken against an opposing bore sets it for a huge swing — it justifies any card in your hand.
- **Contested middle** (bids still in play): standard play, described in the sections below.
- **Only overtricks left** (both teams' bids decided): every remaining trick is worth ±1 and **cards have no value beyond this hand** — keep playing to win tricks; just never read more into them than a point. Cash established winners while you have the lead.

Two important boundaries on the first regime:

- **A bore that loses a trick is dead.** Stop sweeping; fall back to whatever objective is still alive (usually denying the opponents their bid).
- **Don't chase unrealistic sets.** "Win out to deny their bid" is only worth pursuing when the required sweep is close to what your own bid already demanded, or the opposing contract is a bore. The bot's first implementation went into sweep-everything mode whenever opponents sat one trick from a small bid — all hand long, from trick one. Denial is a finishing move, not a lifestyle.

### The Lesson Hiding in the Third Regime

Earlier thinking said: "once your bid is made, conserve your trump and honors." The simulation says that's backwards, and the reason generalizes: **within a hand, a card you "save" with no remaining objective is a card you wasted.** There is no next hand for it. Conservation is only meaningful in the middle regime, where a specific future trick (the one that makes your bid, or sets theirs) needs the card more than this trick does. Once nothing but ±1s remain, straightforward trick-maximizing play *is* optimal play. A version of the bot that ducked "worthless" overtricks measurably lost points — it was donating +1s to the opponents out of misplaced thrift.

## Card Play: Counting and the "Boss" Concept

Strong play in this game is mostly bookkeeping. Track what's been played (plus the flipped card, plus your own hand), and for any card ask: **how many cards still in unknown hands outrank it?** A card with the answer *zero* is **boss** — it cannot lose to anything except a ruff.

Boss status drives almost every follow decision:

- **Opponent winning, players still to act**: play the **cheapest boss winner** if you have one — it wins as surely as your highest card while spending less. With no boss available, fight with your highest non-joker winner. (Pure "lowest card that beats the current winner" — classical whist economy — measured worse here: at +1 per overtrick and -10×bid per set, securing tricks beats saving face cards.)
- **Opponent winning, you act last**: the lowest winner *always* holds — never spend more. (Corollary: "protecting" a King when you're last to act is meaningless; nothing plays after you.)
- **Partner winning**: count before you duck. If players still act and your partner's card can still be beaten — higher cards outstanding, or a known-void opponent who can ruff — overtake with your cheapest boss. If their card is boss, play your lowest and bank the trick. The original bot overtook its partner's winning trump Queen "just in case" even when every higher trump was accounted for; counting ends that.
- **A win is vulnerable** when higher cards remain in unknown hands, or (for non-trump winners) when a remaining opponent is known void in the suit. In no-trump, that ruff risk persists exactly until the live joker is accounted for.

### Reading the other hands (November 2026)

Counting what is gone also tells you who holds what is left. The bots keep three facts per player (`buildCardView`):

- **Void in a suit**: they failed to follow it.
- **Out of trump**: they failed to follow a trump lead (certain), or they were void in the led suit and discarded while an opponent's card was winning (they would normally have ruffed: a read, not a fact, since a human, or a bot searching a small ending, may keep its trump).
- **A cap on their best trump**: an opponent of a HI-joker lead must play their highest trump, so everything they still hold is below that card. A player who discarded under an opponent's winning trump had nothing above it.

A void matters only while its owner still has trump: an opponent who is void but out of trump cannot ruff your winner, and a partner who is void but out of trump cannot ruff for you.

### Ruffing: spend as little trump as the trick needs

Void in the led suit with an opponent winning, **always ruff, with the lowest trump that will hold**:

- **2nd seat: the lowest winning trump.** Your partner still plays behind you and the 4th seat usually has to follow suit, so a high ruff buys nothing and costs a card that would win a later trick. The old bots ruffed with their highest trump here; that single habit cost a partnership about 12 points a game. Even when the only trump that wins is the HI joker, ruff: holding it back was measured (+0.09 ±0.07 points a game with the endings searched) and is switched off, because it declines a trick that can be won.
- **3rd seat: low when the opponent behind cannot over-ruff** (out of trump, or capped below your card) **or should still follow suit** (3 or more cards of the suit unseen and no void shown). Ruff high only against a real over-ruff threat.
- **Partner winning with a shaky card** (a Jack or lower, with a higher card of the suit still out, and the opponent behind not known void): put a low trump on it. Securing the trick is worth more than the trump. Not in no-trump, where the only "trump" is a joker.
- **4th seat** is unchanged: the lowest winner always holds.

## Card Play: Leading

### HI Joker

Leading HI joker wins the trick outright and forces opponents to play their highest trump while your partner plays their lowest — it strips the opponents' best trump and promotes everything your team holds. Lead it early. Held in hand, its only extra value is the forcing effect; it will win exactly one trick whenever it's played.

One thing goes ahead of it: **another boss trump** (the LO joker when you hold both, or the top trump left). It wins just as surely, pulls two opposing trump, and the HI joker's forced-highest lead is still there afterwards.

### Suit Selection

Score each suit and lead from the best one:

1. **Lead suits your partner is void in** — they trump in, and only one of your team's trump gets spent.
2. **Avoid suits opponents are void in** — that's a free ruff for them, as long as they still have trump. (This includes no-trump hands while the live joker is unaccounted for.)
3. **Cash an established boss card nobody can ruff** before leading low — off-suit winners need the lead; jokers and boss trump can win from any seat later. Otherwise prefer suits where you hold the Ace.
4. **Prefer shorter suits** — voids you faster and runs into opponents' voids less.
5. **Don't lead a King while the Ace is unaccounted for** (large hands). On small hands this relaxes — the Ace may simply not have been dealt.
6. **Avoid a suit an opponent chose to lead** — they are short in it or strong in it; either way it is their suit.

### Leading Trump

Leading trump drains your partner's trump along with the opponents', so it needs a reason. Two pay (measured, November 2026): **a boss trump** (a sure trick that pulls two of theirs), and **the lowest of three or more trump when none of them is boss** (yours outlast theirs, and your side cards stop getting ruffed). Both stop once both opponents are known to be out of trump: from there your trump are winners and partner's are ruffs. With one or two small trump, keep them for ruffing. In sweep mode (bores, must-win-out), lead boss trump from the top to strip the field; a borer who leads *low* trump to "feel things out" is busting their own bore — lead strength or don't bore.

## Discarding

When you can't follow and shouldn't trump:
- Discard from your **shortest non-trump suit** to create voids — but only if you hold trump to exploit them; with no trump, voids are worthless, so just dump your lowest card.
- **Protect winners, not ranks.** Don't slough a card just because it's "low" if counting says it's boss, and don't cling to a King whose suit-mates make it dead. A Queen with the A-K-J gone is a winner; a King under a live Ace is a hope.

## The Last Seven Cards: Search Instead of Rules (November 2026)

Everything above is a rule of thumb, and rules of thumb leak most when few cards are left: the right lead or the right ruff depends on exactly who can still hold what. So once a bot holds 7 cards or fewer it stops trusting the rules and works the ending out (`server/game/bot/playSearch.js`):

1. **Deal out the unseen cards many times.** Each sampled deal respects what the table has shown: a player who failed to follow is void; an opponent who followed a HI-joker lead holds no higher trump than the one it was forced to play; a player who closed a trick the other side won had nothing that could win it. Nine deals in ten also trust what a losing card tells: a player who followed suit without taking the trick holds nothing lower in that suit and, from the 3rd seat on, under an opponent's winning card of the suit, nothing above that card either (a King under their Ace was the last one). The tenth deal ignores this, since people do not always play their lowest. Unlike bridge, many cards are simply not dealt (on a 4-card hand, 37 of 54), so the bids matter too: deals where a hand's trick-taking power fits what its owner bid are kept in preference to deals where it does not.
2. **Solve each sampled deal exactly**, all four hands face up, for every legal card.
3. **Play the card with the best average hand score** (our points minus theirs under the real contract: bids, bores, tricks already taken). Averaging the score rather than the tricks is what makes it play for the contract: it takes the sure trick that makes the bid over the line that wins one more trick most of the time and gets set the rest.

The rule-based card is kept on an exact tie, above 7 cards, and whenever the bot's memory does not cover the whole hand (a bot that takes a seat mid-hand gets the hand's played tricks and the open trick replayed into its memory first, so it searches like one that watched from the deal). Last to play, the search only ever considers cards that win a trick that can be won: it never declines one.

Against the old rule-only bots the search alone wins 61.6% of paired games, about 40 points per game (sim README, "Play search"); with the hand-reading rules above for the bigger hands, 62.0% and about 44 points ("Combined play"). The search has known blind spots: it assumes everyone sees every card from here on, so it never plays to hide a card or to make a defender guess.

## Game-Level Score Awareness

Shift risk tolerance with the scoreboard, late in the game only:
- **Behind by 30+ with few hands left**: bid up the close calls, take the marginal bores. Safe play locks in the loss.
- **Ahead by 30+ late**: take the discount on close calls; deny variance.
- **Early game**: play straight — there's time for the math to work.

## The 4-Card Hand (Rainbow)

A rainbow (one card of each suit) pays +10 even if you're set, and rainbow hands are structurally weak (exactly one trump, no voids). Bid the hand on its trick-taking merit and treat the bonus as found money — never bid *for* it.

## What 250,000 Games Taught Us (Counterintuitive Findings)

1. **Stacked conservatism loses.** Pessimistic evaluation + floor rounding was the right amount for that evaluation; every additional "to be safe" adjustment (first-bidder discounts, strong-hand trims) measurably cost win rate. One layer of safety, applied once — and since November 2026 that layer is the expected-value calculation itself (see "Bid the expected value").
2. **More aggression also loses.** Adding ~half a trick of bid aggression tripled the set rate and lost games. The make-rate sweet spot is ~90%; both directions away from it are downhill.
3. **Low trump is never worthless.** Zeroing mid/low trump value was worth several points a hand in underbids. If it can ruff, it counts.
4. **There is no card conservation without an objective.** Once both contracts are decided, "saving" a card wastes it. Play every remaining trick to win.
5. **Secure beats cheap when contesting.** Cheapest *boss* winner first; failing that, fight high. Classical lowest-that-beats economy assumes a scoring system this game doesn't have.
6. **A partner's safe win is sacred; a vulnerable one isn't.** Count, then duck or overtake — don't guess by rank.
7. **Bores are a small-hand weapon, and ~80% success beats ~90%.** Bore whenever the sweep chance clears the break-even (~60%), reading the bids actually seen; only locks counter-bore an opponent.
8. **The flipped card is information.** Promote honors under it; in no-trump, know where the live joker is before calling anything safe.
9. **Ruff low.** "Secure beats cheap" holds when following suit; it does not hold for ruffs before the last seat. The highest-trump ruff was the single biggest play leak found (about 12 points a game per partnership).

---

*The bot personalities (Sharon, Danny, Mike, Zach) deliberately deviate from this guide in small, characterful ways — trimmed bids, flashy overspends, the occasional partner overtake. Those are features, not strategy: see `server/game/bot/personalities.js`. Mary plays the guide.*
