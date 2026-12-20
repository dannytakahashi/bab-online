/**
 * The yardstick's version, stored with every grade (its own file, so the
 * server reads it without loading the grader). Raise it when a grade would
 * come out different, or hold more: grade.js, replay.js, worlds.js, or the bids and cards
 * of the bots. Every game still holding its cards is then graded again
 * (ratingQueue.js), so all ratings are measured against the same Mary.
 */

'use strict';

module.exports = { RATING_V: 2 };
