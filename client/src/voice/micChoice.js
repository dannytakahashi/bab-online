/**
 * The microphone picked in the gear menu, remembered in this browser (owner
 * 2026-11-29: a Mac player was silent to everyone after a page reload opened
 * the browser's default microphone). It is the device's, not a person's:
 * sign-out keeps it (unlike the tab's mute choice, voiceSessionMute.js).
 *
 * Kept: {id, label} as JSON in localStorage (safeLocalStorage: blocked
 * storage keeps it for this page only). The label is only for matching the
 * same microphone under another id (Safari can rotate ids); neither is ever
 * sent or logged. Anything malformed or oversized reads as no pick.
 *
 * VoiceChatManager decides when: saved once a pick took effect (or made
 * before any microphone is held), read when a microphone is opened. A
 * microphone that is missing for now keeps its place here.
 */

import { safeLocalStorage } from '../utils/safeStorage.js';

export const MIC_CHOICE_KEY = 'bab.micChoice';
/** Bounds on what is stored and read back (real ids are 64 characters or fewer). */
export const MIC_ID_MAX = 512;
export const MIC_LABEL_MAX = 256;
const MIC_RAW_MAX = 4096;

/** The browser's own "default" entry (or none at all): no pick. */
export function isDefaultMic(deviceId) {
  return typeof deviceId !== 'string' || deviceId === '' || deviceId === 'default';
}

/** A well-formed choice, or null (the default entry, garbage, an oversized id). */
export function toMicChoice(deviceId, label = '') {
  if (isDefaultMic(deviceId) || deviceId.length > MIC_ID_MAX) return null;
  // a label too long to store is only no label: it can match nothing
  const l = typeof label === 'string' && label.length <= MIC_LABEL_MAX ? label : '';
  return { deviceId, label: l };
}

/** @returns {{deviceId: string, label: string}|null} the remembered microphone */
export function loadMicChoice() {
  const raw = safeLocalStorage().getItem(MIC_CHOICE_KEY);
  if (typeof raw !== 'string' || raw === '' || raw.length > MIC_RAW_MAX) return null;
  try {
    const v = JSON.parse(raw);
    return v && typeof v === 'object' ? toMicChoice(v.id, v.label) : null;
  } catch {
    return null;
  }
}

/** Remember a choice (null: the default, which forgets it). */
export function saveMicChoice(choice) {
  if (!choice) {
    safeLocalStorage().removeItem(MIC_CHOICE_KEY);
    return;
  }
  safeLocalStorage().setItem(MIC_CHOICE_KEY, JSON.stringify({ id: choice.deviceId, label: choice.label }));
}

/** Forget the remembered microphone. */
export function forgetMicChoice() {
  saveMicChoice(null);
}

/**
 * The input with the choice's own (non-empty) label under another id.
 * @param {{deviceId: string, label: string}} choice
 * @param {Array<{deviceId: string, label: string}>} inputs - audio inputs with the browser's own labels
 * @returns {{deviceId: string, label: string}|null}
 */
export function matchMicByLabel(choice, inputs) {
  if (!choice?.label) return null;
  return (inputs || []).find((d) => d.label === choice.label && d.deviceId !== choice.deviceId && !isDefaultMic(d.deviceId)) || null;
}
