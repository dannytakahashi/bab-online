/**
 * What a skill rating means, in words (owner 2026-12-19): a small tip on the
 * Leaderboard's Rating cells. A mouse resting on the rating or keyboard focus
 * shows it; a click or a tap shows it too (a tablet has no hover) and hides it
 * again; Escape hides it and leaves the page open. One tip for the page, over
 * the dialog (the table scrolls, so a tip inside it would be cut off).
 *
 * The words are the same in every client: LeaderboardColumn.explain in
 * LeaderboardEntry.swift and in ProfileModels.kt.
 */

import { el } from '../kit/index.js';

/** Whole games the skill rating needs (server game/rating/ratings.js RATED_GAMES). */
export const RATED_GAMES = 30;
/** The Mary bot's rating (ratings.js MARY_RATING). */
const MARY_RATING = 1500;
const TIP_ID = 'ratingTip';
const MARGIN = 8;

/** Games in 100 won with Mary bots in the other three seats (the inverse of ratings.js toRating). */
export const winsInHundred = (rating) => Math.round(100 / (1 + 10 ** ((MARY_RATING - rating) / 400)));

/**
 * @param {{username: string, rating?: number, ratingError?: number, ratingGames?: number}} player
 * @param {string|null} me - my username ("Your choices ...")
 * @returns {string} '' for a player with no graded game
 */
export function explainRating(player, me = null) {
  const { username, rating, ratingError, ratingGames } = player;
  if (!Number.isFinite(rating)) {
    if (!(ratingGames > 0)) return '';
    const left = Math.max(1, RATED_GAMES - ratingGames);
    return `${left} more ${left === 1 ? 'game' : 'games'} until a first rating.`;
  }
  const mine = !!me && username === me;
  const whose = mine ? 'Your' : `${username}'s`;
  const team = mine ? 'your team' : `${username}'s team`;
  const wins = winsInHundred(rating);
  const off = Math.abs(wins - 50);
  const games = off === 1 ? 'win' : 'wins';
  const seats = `With Mary bots in the other three seats, ${team} would win about ${wins} games in 100`;
  let text;
  if (wins < 50) text = `${whose} choices cost about ${off} ${games} in 100. ${seats} instead of 50.`;
  else if (wins > 50) text = `${whose} choices add about ${off} ${games} in 100. ${seats} instead of 50.`;
  else text = `${whose} choices are about as good as the Mary bot's. ${seats}.`;
  return Number.isFinite(ratingError)
    ? `${text} The true rating is very likely between ${rating - ratingError} and ${rating + ratingError}.`
    : text;
}

let tip = null;
let shownFor = null;
let how = null; // 'hover' | 'focus' | 'click'
let stop = null;

export function hideRatingTip() {
  stop?.();
  stop = null;
  shownFor?.removeAttribute('aria-describedby');
  tip?.remove();
  tip = shownFor = how = null;
}

function place(target) {
  const at = target.getBoundingClientRect();
  const box = tip.getBoundingClientRect();
  const left = Math.min(Math.max(MARGIN, at.left + at.width / 2 - box.width / 2), window.innerWidth - box.width - MARGIN);
  const below = at.bottom + MARGIN;
  const top = below + box.height + MARGIN > window.innerHeight ? Math.max(MARGIN, at.top - box.height - MARGIN) : below;
  tip.style.left = `${Math.round(left)}px`;
  tip.style.top = `${Math.round(top)}px`;
}

function show(target, text, by) {
  if (shownFor === target) { how = by; return; }
  hideRatingTip();
  tip = el('div', { className: 'rating-tip kit-elev-3', attrs: { id: TIP_ID, role: 'tooltip' }, text });
  document.body.appendChild(tip);
  shownFor = target;
  how = by;
  target.setAttribute('aria-describedby', TIP_ID);
  place(target);
  // capture on the window: before the Modal's own Escape
  const key = (e) => {
    if (e.key !== 'Escape') return;
    e.stopPropagation();
    e.preventDefault();
    hideRatingTip();
  };
  const down = (e) => { if (!target.contains(e.target)) hideRatingTip(); };
  const scrolled = () => hideRatingTip();
  window.addEventListener('keydown', key, true);
  window.addEventListener('pointerdown', down, true);
  window.addEventListener('scroll', scrolled, true);
  window.addEventListener('resize', scrolled);
  stop = () => {
    window.removeEventListener('keydown', key, true);
    window.removeEventListener('pointerdown', down, true);
    window.removeEventListener('scroll', scrolled, true);
    window.removeEventListener('resize', scrolled);
  };
}

/**
 * A rating's button with its tip.
 * @param {{className: string, children: HTMLElement[], text: string}} options - `text` the tip's words
 */
export function createRatingButton({ className, children, text }) {
  const button = el('button', { className: `lb-rating-btn ${className}`, attrs: { type: 'button' }, children });
  let pressed = false; // focus from a press: the click decides, not the focus
  button.addEventListener('pointerdown', () => { pressed = true; });
  button.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && shownFor !== button) show(button, text, 'hover'); });
  button.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse' && shownFor === button && how === 'hover') hideRatingTip(); });
  button.addEventListener('focus', () => { if (!pressed) show(button, text, 'focus'); });
  button.addEventListener('blur', () => { pressed = false; if (shownFor === button) hideRatingTip(); });
  button.addEventListener('click', () => {
    pressed = false;
    if (shownFor === button && how !== 'hover') hideRatingTip();
    else show(button, text, 'click');
  });
  return button;
}
