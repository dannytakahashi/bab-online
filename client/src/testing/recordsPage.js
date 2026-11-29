/**
 * Tests: the Records view of the Leaderboard page (2026-11-28), opened the
 * way a player does (the page, its Records tab) and answered.
 */
import { showLeaderboardPage, updateRecordsPage, removeLeaderboardPage } from '../ui/screens/LeaderboardPage.js';

export const recordsTab = () => document.querySelector('#leaderboardPageModal [data-tab="records"]');
export const leaderboardTab = () => document.querySelector('#leaderboardPageModal [data-tab="leaderboard"]');

/** Open the page, choose Records, answer its request. */
export function openRecords(records, totalGames, socket = null, scope = 'human', periodGames = undefined) {
  showLeaderboardPage([], socket, scope);
  recordsTab().click();
  updateRecordsPage(records, totalGames, scope, periodGames);
}

export const closeRecords = removeLeaderboardPage;
