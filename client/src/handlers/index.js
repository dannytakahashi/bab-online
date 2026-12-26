/**
 * Socket event handler registration.
 *
 * Organizes the 33+ event handlers into modules by domain.
 * Each handler module exports a registerHandlers function.
 */

import { registerAuthHandlers } from './authHandlers.js';
import { registerLobbyHandlers } from './lobbyHandlers.js';
import { registerGameHandlers, cleanupGameHandlers as cleanupGame } from './gameHandlers.js';
import { registerChatHandlers } from './chatHandlers.js';
import { registerProfileHandlers } from './profileHandlers.js';
import { registerLeaderboardHandlers } from './leaderboardHandlers.js';
import { registerRecordsHandlers } from './recordsHandlers.js';
import { registerTournamentHandlers } from './tournamentHandlers.js';
import { registerVoiceHandlers } from './voiceHandlers.js';

/**
 * Register all socket event handlers.
 *
 * @param {SocketManager} socketManager - Socket manager instance
 * @param {Object} callbacks - UI callbacks for updates
 */
export function registerAllHandlers(socketManager, callbacks = {}) {
  const {
    // Auth callbacks
    onSignInSuccess,
    onSignInError,
    onSignUpSuccess,
    onSignUpError,
    onForceLogout,
    onSessionSuperseded,
    onServerShutdown,
    onActiveGameFound,
    // Lobby callbacks
    onMainRoomJoined,
    onMainRoomMessage,
    onLobbiesUpdated,
    onJoinPrivateLobbyResponse,
    onOnlineList,
    onMainRoomPlayerJoined,
    onMainRoomPlayerLeft,
    onLobbyCreated,
    onLobbyReturn,
    onPlayerReadyUpdate,
    onLobbyMessage,
    onLobbyPlayerLeft,
    onLobbyPlayerJoined,
    onLeftLobby,
    onAllPlayersReady,
    // Spectator callbacks
    onSpectatorJoined,
    // Game callbacks
    onPositionUpdate,
    onGameStart,
    onStartDraw,
    onYouDrew,
    onPlayerDrew,
    onTeamsAnnounced,
    onCreateUI,
    onBidReceived,
    onDoneBidding,
    onUpdateTurn,
    onCardPlayed,
    onTrickComplete,
    onHandComplete,
    onGameEnd,
    onRainbow,
    onDestroyHands,
    onAbortGame,
    onPlayerDisconnected,
    onPlayerReconnected,
    onRejoinSuccess,
    onRejoinFailed,
    // Resignation & Lazy Mode callbacks
    onResignationAvailable,
    onPlayerResigned,
    onPlayerLazyMode,
    onPlayerActiveMode,
    onGameLogEntry,
    onLeftGame,
    onRestorePlayerState,
    onActionRejected,
    onStateSnapshot,
    onSpectatorsUpdated,
    onBidClock,
    onBidTimedOut,
    onAssistHint,
    onAssistState,
    // Chat callbacks
    onChatMessage,
    // Voice callbacks
    onVoiceSettings,
    onVoicePeers,
    onTournamentVoiceStatus,
    onVoiceSameRoom,
    onVoiceSameRoomHint,
    onSameRoomSync,
    // Profile callbacks
    onProfileReceived,
    onProfileError,
    onProfilePicUpdated,
    onProfilePicUpdateError,
    onCustomProfilePicUploaded,
    onCustomProfilePicUploadError,
    onSearchPlayersResult,
    onPlayerCards,
    onGameHistory,
    onGameDetail,
    onGameNotes,
    onGameNoteResult,
    onPlayerProfileReceived,
    onBadgesAwarded,
    // Leaderboard callbacks
    onLeaderboardReceived,
    onLeaderboardError,
    // Records callbacks
    onRecordsReceived,
    onRecordsError,
    // Tournament callbacks
    onTournamentCreated,
    onTournamentJoined,
    onTournamentPlayerJoined,
    onTournamentPlayerLeft,
    onTournamentReadyUpdate,
    onTournamentSettingsUpdated,
    onTournamentMessage,
    onTournamentRoundStart,
    onTournamentGames,
    onTournamentGameAssignment,
    onTournamentGameComplete,
    onTournamentRoundComplete,
    onTournamentComplete,
    onTournamentLeft,
    onTournamentCancelled,
    onCutForABuck,
  } = callbacks;

  // Register auth handlers
  registerAuthHandlers(socketManager, {
    onSignInSuccess,
    onSignInError,
    onSignUpSuccess,
    onSignUpError,
    onForceLogout,
    onSessionSuperseded,
    onServerShutdown,
    onActiveGameFound,
  });

  // Register lobby handlers
  registerLobbyHandlers(socketManager, {
    onMainRoomJoined,
    onMainRoomMessage,
    onLobbiesUpdated,
    onJoinPrivateLobbyResponse,
    onOnlineList,
    onMainRoomPlayerJoined,
    onMainRoomPlayerLeft,
    onLobbyCreated,
    onLobbyReturn,
    onPlayerReadyUpdate,
    onLobbyMessage,
    onLobbyPlayerLeft,
    onLobbyPlayerJoined,
    onLeftLobby,
    onAllPlayersReady,
    onSpectatorJoined,
  });

  // Register game handlers
  registerGameHandlers(socketManager, {
    onPositionUpdate,
    onGameStart,
    onStartDraw,
    onYouDrew,
    onPlayerDrew,
    onTeamsAnnounced,
    onCreateUI,
    onBidReceived,
    onDoneBidding,
    onUpdateTurn,
    onCardPlayed,
    onTrickComplete,
    onHandComplete,
    onGameEnd,
    onRainbow,
    onDestroyHands,
    onAbortGame,
    onPlayerDisconnected,
    onPlayerReconnected,
    onRejoinSuccess,
    onRejoinFailed,
    onResignationAvailable,
    onPlayerResigned,
    onPlayerLazyMode,
    onPlayerActiveMode,
    onGameLogEntry,
    onLeftGame,
    onRestorePlayerState,
    onActionRejected,
    onStateSnapshot,
    onSpectatorsUpdated,
    onBidClock,
    onBidTimedOut,
    onAssistHint,
    onAssistState,
  });

  // Register chat handlers
  registerChatHandlers(socketManager, {
    onChatMessage,
  });

  // Register profile handlers
  registerProfileHandlers(socketManager, {
    onProfileReceived,
    onProfileError,
    onProfilePicUpdated,
    onProfilePicUpdateError,
    onCustomProfilePicUploaded,
    onCustomProfilePicUploadError,
    onSearchPlayersResult,
    onPlayerCards,
    onGameHistory,
    onGameDetail,
    onGameNotes,
    onGameNoteResult,
    onPlayerProfileReceived,
    onBadgesAwarded,
  });

  // Register leaderboard handlers
  registerLeaderboardHandlers(socketManager, {
    onLeaderboardReceived,
    onLeaderboardError,
  });

  // Register records handlers
  registerRecordsHandlers(socketManager, {
    onRecordsReceived,
    onRecordsError,
  });

  // Register voice handlers (signaling is self-contained; voiceSettings
  // goes to the page: the spectator talk mode, the switch, the pill)
  registerVoiceHandlers(socketManager, { onVoiceSettings, onVoicePeers, onTournamentVoiceStatus, onVoiceSameRoom, onVoiceSameRoomHint, onSameRoomSync });

  // Register tournament handlers
  registerTournamentHandlers(socketManager, {
    onTournamentCreated,
    onTournamentJoined,
    onTournamentPlayerJoined,
    onTournamentPlayerLeft,
    onTournamentReadyUpdate,
    onTournamentSettingsUpdated,
    onTournamentMessage,
    onTournamentRoundStart,
    onTournamentGames,
    onTournamentGameAssignment,
    onTournamentGameComplete,
    onTournamentRoundComplete,
    onTournamentComplete,
    onTournamentLeft,
    onTournamentCancelled,
    onCutForABuck,
  });
}

/**
 * Unregister all game handlers (for cleanup between games).
 */
export function cleanupGameHandlers(socketManager) {
  cleanupGame(socketManager);
}

// Re-export individual register functions for selective use
export { registerAuthHandlers } from './authHandlers.js';
export { registerLobbyHandlers } from './lobbyHandlers.js';
export { registerGameHandlers } from './gameHandlers.js';
export { registerChatHandlers } from './chatHandlers.js';
export { registerProfileHandlers } from './profileHandlers.js';
export { registerLeaderboardHandlers } from './leaderboardHandlers.js';
export { registerRecordsHandlers } from './recordsHandlers.js';
export { registerTournamentHandlers } from './tournamentHandlers.js';
export { registerVoiceHandlers } from './voiceHandlers.js';
