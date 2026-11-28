/**
 * The room lines held until the table's game log is up (ui/earlyLog.js,
 * main.js): the draw's lines (review 2026-11-28: "Partners don't rotate this
 * game: ..." and "Partners rotate: ..." were dropped on the web) survive
 * createUI and come after 'Game started!' with the lines after createUI.
 */
import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { createEarlyLog, EARLY_LOG_MAX } from './earlyLog.js';

describe('the early log', () => {
  it('startDraw opens it, createUI keeps the draw\'s lines, the log takes them in order', () => {
    const log = createEarlyLog();
    expect(log.push(['dropped before any table'])).toBe(false);
    log.open(); // startDraw
    expect(log.push(["Partners don't rotate this game: Fay's app needs a refresh."])).toBe(true);
    log.open(); // createUI
    expect(log.push(['Fay is playing with the tutorial.'])).toBe(true);
    expect(log.take()).toEqual([["Partners don't rotate this game: Fay's app needs a refresh."], ['Fay is playing with the tutorial.']]);
    expect(log.isOpen).toBe(false);
    expect(log.push(['after the log is up'])).toBe(false);
  });

  it('a rejoin (the replay brings the lines) or leaving the table forgets them; it holds at most EARLY_LOG_MAX', () => {
    const log = createEarlyLog();
    log.open();
    log.push(['x']);
    log.close();
    expect(log.take()).toEqual([]);
    log.open();
    for (let i = 0; i < EARLY_LOG_MAX + 5; i++) log.push([`l${i}`]);
    expect(log.take()).toHaveLength(EARLY_LOG_MAX);
  });

  it('main.js opens it at startDraw (when no log is up) and keeps it at createUI', () => {
    const src = readFileSync(path.join(path.dirname(fileURLToPath(import.meta.url)), '../main.js'), 'utf8');
    const startDraw = src.slice(src.indexOf('onStartDraw: (data) => {'), src.indexOf('onYouDrew: (data) => {'));
    expect(startDraw).toMatch(/if \(!gameLogInstance\?\.container\?\.isConnected\) earlyLog\.open\(\);/);
    const createUI = src.slice(src.indexOf('onCreateUI: (data) => {'), src.indexOf('onCreateUI: (data) => {') + 1200);
    expect(createUI).toMatch(/earlyLog\.open\(\);/);
    expect(src).not.toMatch(/earlyLogLines = \[\]/);
  });
});
