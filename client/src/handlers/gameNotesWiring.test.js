import { describe, it, expect, vi } from 'vitest';
import { registerAllHandlers } from './index.js';

/**
 * registerAllHandlers names every callback it hands on: one left out there
 * is dropped without an error (the results' Notes panel never appeared,
 * found in a live run 2026-12-07).
 */
describe('game notes reach main.js through registerAllHandlers', () => {
  function register(callbacks) {
    const listeners = new Map();
    const on = (event, fn) => listeners.set(event, fn);
    // every other method a registrar may call is a no-op
    const socketManager = new Proxy({ on, onGame: on }, { get: (t, k) => t[k] ?? (() => {}) });
    registerAllHandlers(socketManager, callbacks);
    return listeners;
  }

  it('hands gameNotes to onGameNotes', () => {
    const onGameNotes = vi.fn();
    const data = { gameId: 'g1', notes: [] };
    register({ onGameNotes }).get('gameNotes')(data);
    expect(onGameNotes).toHaveBeenCalledWith(data);
  });

  it('hands addGameNoteResponse to onGameNoteResult', () => {
    const onGameNoteResult = vi.fn();
    const data = { success: true, gameId: 'g1' };
    register({ onGameNoteResult }).get('addGameNoteResponse')(data);
    expect(onGameNoteResult).toHaveBeenCalledWith(data);
  });
});
