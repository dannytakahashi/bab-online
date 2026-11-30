/**
 * The remembered microphone's storage (voice/micChoice.js): what is kept,
 * and everything malformed, oversized or blocked reading as no pick.
 */
import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { MIC_CHOICE_KEY, MIC_ID_MAX, MIC_LABEL_MAX, loadMicChoice, saveMicChoice, forgetMicChoice, toMicChoice, matchMicByLabel, isDefaultMic } from './micChoice.js';
import { safeLocalStorage } from '../utils/safeStorage.js';
import { clearAllSessionData } from '../utils/sessionPersistence.js';

const raw = (v) => safeLocalStorage().setItem(MIC_CHOICE_KEY, v);
beforeEach(() => forgetMicChoice());
afterEach(() => forgetMicChoice());

describe('the remembered microphone', () => {
  it('keeps the id and the label, and nothing else', () => {
    saveMicChoice(toMicChoice('usb-1', 'USB Mic'));
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB Mic' });
    expect(JSON.parse(safeLocalStorage().getItem(MIC_CHOICE_KEY))).toEqual({ id: 'usb-1', label: 'USB Mic' });
  });

  it('the default entry is no pick, and saving it forgets', () => {
    expect(isDefaultMic('default')).toBe(true);
    expect(isDefaultMic('')).toBe(true);
    expect(isDefaultMic(null)).toBe(true);
    expect(isDefaultMic('usb-1')).toBe(false);
    saveMicChoice(toMicChoice('usb-1', 'USB'));
    saveMicChoice(toMicChoice('default', 'Default - Built-in'));
    expect(loadMicChoice()).toBeNull();
    expect(safeLocalStorage().getItem(MIC_CHOICE_KEY)).toBeNull();
  });

  it('is the device\'s: a sign-out keeps it', () => {
    saveMicChoice(toMicChoice('usb-1', 'USB'));
    clearAllSessionData();
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB' });
  });

  it.each([
    ['not JSON', '{oops'],
    ['empty', ''],
    ['null', 'null'],
    ['a string', '"usb-1"'],
    ['a number', '7'],
    ['an array', '["usb-1"]'],
    ['no id', '{"label":"USB"}'],
    ['an id that is no string', '{"id":{"exact":"x"},"label":"USB"}'],
    ['an empty id', '{"id":"","label":"USB"}'],
    ['the default id', '{"id":"default","label":"USB"}'],
    ['an oversized id', JSON.stringify({ id: 'x'.repeat(MIC_ID_MAX + 1), label: 'USB' })],
    ['an oversized value', JSON.stringify({ id: 'usb-1', label: 'USB', pad: 'x'.repeat(5000) })],
  ])('%s reads as no pick', (_n, v) => {
    raw(v);
    expect(loadMicChoice()).toBeNull();
  });

  it('a label that is no string, or too long, is no label (the id still counts)', () => {
    raw('{"id":"usb-1","label":42}');
    expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: '' });
    expect(toMicChoice('usb-1', 'x'.repeat(MIC_LABEL_MAX + 1))).toEqual({ deviceId: 'usb-1', label: '' });
    expect(toMicChoice('x'.repeat(MIC_ID_MAX + 1), 'USB')).toBeNull();
  });

  it('blocked storage: no pick, nothing thrown, and a pick lasts for this page', () => {
    const saved = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
    Object.defineProperty(globalThis, 'localStorage', { configurable: true, get() { throw new DOMException('blocked', 'SecurityError'); } });
    try {
      expect(loadMicChoice()).toBeNull();
      saveMicChoice(toMicChoice('usb-1', 'USB'));
      expect(loadMicChoice()).toEqual({ deviceId: 'usb-1', label: 'USB' });
      forgetMicChoice();
      expect(loadMicChoice()).toBeNull();
    } finally {
      if (saved) Object.defineProperty(globalThis, 'localStorage', saved);
      else delete globalThis.localStorage;
    }
  });

  it('matches the same label under another id; never an empty label, the same id or the default entry', () => {
    const inputs = [
      { deviceId: 'default', label: 'USB' },
      { deviceId: 'usb-1', label: 'USB' },
      { deviceId: '', label: 'USB' },
      { deviceId: 'b', label: 'Built-in' },
      { deviceId: 'usb-2', label: 'USB' },
    ];
    expect(matchMicByLabel({ deviceId: 'usb-1', label: 'USB' }, inputs)?.deviceId).toBe('usb-2');
    expect(matchMicByLabel({ deviceId: 'usb-1', label: 'Headset' }, inputs)).toBeNull();
    expect(matchMicByLabel({ deviceId: 'x', label: '' }, [{ deviceId: 'y', label: '' }])).toBeNull();
    expect(matchMicByLabel(null, inputs)).toBeNull();
    expect(matchMicByLabel({ deviceId: 'x', label: 'USB' }, undefined)).toBeNull();
  });
});
