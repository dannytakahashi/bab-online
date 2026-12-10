import { describe, it, expect, beforeEach, vi } from 'vitest';
import { CardManager } from './CardManager.js';
import { CARD_CONFIG } from '../config.js';

// Mock global Phaser (loaded via script tag in production, not available in test)
globalThis.Phaser = {
  Geom: {
    Rectangle: class Rectangle {
      constructor(x, y, width, height) {
        this.x = x; this.y = y; this.width = width; this.height = height;
      }
      static Contains() { return true; }
    },
  },
};

// Mock Phaser scene
function createMockScene() {
  const sprites = [];

  return {
    scale: {
      width: 1920,
      height: 1080,
    },
    add: {
      sprite: vi.fn((x, y, texture, frame) => {
        const sprite = {
          x,
          y,
          texture,
          frame,
          scale: 1,
          depth: 0,
          data: {},
          setScale: vi.fn(function (s) {
            this.scale = s;
            return this;
          }),
          setDepth: vi.fn(function (d) {
            this.depth = d;
            return this;
          }),
          setData: vi.fn(function (key, value) {
            this.data[key] = value;
            return this;
          }),
          getData: vi.fn(function (key) {
            return this.data[key];
          }),
          setInteractive: vi.fn().mockReturnThis(),
          on: vi.fn(),
          destroy: vi.fn(),
        };
        sprites.push(sprite);
        return sprite;
      }),
    },
    tweens: {
      add: vi.fn((config) => {
        // Immediately complete tween for testing
        if (config.onComplete) {
          config.onComplete();
        }
        return {};
      }),
    },
    time: {
      delayedCall: vi.fn((delay, callback) => {
        // Execute callback immediately for testing
        callback();
        return {};
      }),
    },
    input: {
      setDefaultCursor: vi.fn(),
    },
    _sprites: sprites,
  };
}

describe('CardManager', () => {
  let manager;
  let mockScene;

  beforeEach(() => {
    mockScene = createMockScene();
    manager = new CardManager(mockScene);
  });

  describe('getTextureKey', () => {
    it('returns correct key for regular card', () => {
      expect(manager.getTextureKey({ rank: 'A', suit: 'spades' })).toBe('a_spades');
      expect(manager.getTextureKey({ rank: 'K', suit: 'Hearts' })).toBe('k_hearts');
    });

    it('returns correct key for jokers', () => {
      expect(manager.getTextureKey({ rank: 'HI', suit: 'joker' })).toBe('hi_joker');
      expect(manager.getTextureKey({ rank: 'LO', suit: 'joker' })).toBe('lo_joker');
    });
  });

  describe('calculateHandPositions', () => {
    it('returns correct number of positions', () => {
      const positions = manager.calculateHandPositions(5, 1920);
      expect(positions).toHaveLength(5);
    });

    it('centers single card at screen center', () => {
      // With screenWidth=1920, single card should be at x=960 (center)
      const positions = manager.calculateHandPositions(1, 1920);
      expect(positions[0].x).toBe(960);
      // Y position is calculated from scene.scale.height
      expect(positions[0].y).toBeDefined();
    });

    it('spreads cards with correct spacing', () => {
      // At 1920 width, scaleFactorX = 1, so spacing = HAND_SPACING (50)
      const positions = manager.calculateHandPositions(3, 1920);
      const spacing = CARD_CONFIG.HAND_SPACING;

      expect(positions[1].x - positions[0].x).toBe(spacing);
      expect(positions[2].x - positions[1].x).toBe(spacing);
    });
  });

  describe('the /help suggested card (setSuggestedCard)', () => {
    const buttons = () => [...document.querySelectorAll('.hud-hand__card')];
    beforeEach(() => document.body.replaceChildren());

    it('marks it in the keyboard hand (ring and "(suggested)"), kept across a redraw, cleared by null', () => {
      manager.displayHand([{ rank: 'A', suit: 'spades' }, { rank: '9', suit: 'diamonds' }], { animate: false });
      manager.setSuggestedCard({ suit: 'diamonds', rank: '9' });
      expect(manager.suggestedCardKey()).toBe('9_diamonds');
      const marked = () => buttons().filter((b) => b.classList.contains('is-suggested')).map((b) => b.dataset.key);
      expect(marked()).toEqual(['9_diamonds']);
      expect(buttons().find((b) => b.dataset.key === '9_diamonds').getAttribute('aria-label')).toMatch(/\(suggested\)$/);
      // a redraw of the same hand (a render) keeps it
      manager.displayHand([{ rank: 'A', suit: 'spades' }, { rank: '9', suit: 'diamonds' }], { animate: false });
      expect(marked()).toEqual(['9_diamonds']);
      manager.setSuggestedCard(null);
      expect(marked()).toEqual([]);
      expect(manager.suggestedCardKey()).toBeNull();
    });

    it('the halo is drawn on the table behind the sprite and follows it every frame (a hover lift moves it too); gone with the suggestion', () => {
      const listeners = new Map();
      mockScene.events = {
        on: vi.fn((ev, fn) => listeners.set(ev, fn)),
        off: vi.fn((ev, fn) => { if (listeners.get(ev) === fn) listeners.delete(ev); }),
      };
      const glow = {
        active: true,
        clear: vi.fn(), lineStyle: vi.fn(), strokeRoundedRect: vi.fn(),
        setPosition: vi.fn(function (x, y) { this.x = x; this.y = y; return this; }),
        setRotation: vi.fn(), setDepth: vi.fn(function (d) { this.depth = d; return this; }),
        setVisible: vi.fn(function (v) { this.visible = v; return this; }),
        destroy: vi.fn(),
      };
      mockScene.add.graphics = vi.fn(() => glow);
      manager.displayHand([{ rank: 'A', suit: 'spades' }, { rank: '9', suit: 'diamonds' }], { animate: false });
      const sprite = mockScene._sprites.find((sp) => sp.getData('card').rank === '9');
      manager.setSuggestedCard({ suit: 'diamonds', rank: '9' });
      expect(mockScene.add.graphics).toHaveBeenCalledTimes(1);
      expect(glow.strokeRoundedRect).toHaveBeenCalled();
      expect([glow.x, glow.y]).toEqual([sprite.x, sprite.y]);
      expect(glow.depth).toBe(sprite.depth - 0.25); // under the card, over the one to its left
      // the hover lift (a tween moves the sprite): the next frame's postupdate follows
      sprite.y -= 20;
      listeners.get('postupdate')();
      expect(glow.y).toBe(sprite.y);
      // drawn once per size, not every frame
      expect(glow.clear).toHaveBeenCalledTimes(1);
      manager.setSuggestedCard(null);
      expect(glow.destroy).toHaveBeenCalled();
      expect(listeners.has('postupdate')).toBe(false);
    });
  });

  describe('displayHand', () => {
    it('creates sprites for each card', () => {
      const cards = [
        { rank: 'A', suit: 'spades' },
        { rank: 'K', suit: 'hearts' },
      ];

      manager.displayHand(cards, { animate: false });

      expect(mockScene.add.sprite).toHaveBeenCalledTimes(2);
      expect(manager.getHandCount()).toBe(2);
    });

    it('does nothing with empty cards', () => {
      manager.displayHand([]);

      expect(mockScene.add.sprite).not.toHaveBeenCalled();
      expect(manager.getHandCount()).toBe(0);
    });

    it('clears existing hand before displaying new one', () => {
      const cards1 = [{ rank: 'A', suit: 'spades' }];
      const cards2 = [{ rank: 'K', suit: 'hearts' }];

      manager.displayHand(cards1, { animate: false });
      manager.displayHand(cards2, { animate: false });

      expect(manager.getHandCount()).toBe(1);
    });

    it('sets card data on sprites', () => {
      const card = { rank: 'A', suit: 'spades' };
      manager.displayHand([card], { animate: false });

      const sprite = mockScene._sprites[0];
      expect(sprite.setData).toHaveBeenCalledWith('card', card);
      expect(sprite.setData).toHaveBeenCalledWith('index', 0);
    });
  });

  describe('setCardClickHandler', () => {
    it('stores click handler', () => {
      const handler = vi.fn();
      manager.setCardClickHandler(handler);

      expect(manager._onCardClick).toBe(handler);
    });

    it('a pointer press says it came from the pointer (a double-click\'s second press is quiet); the keyboard\'s does not', () => {
      const handler = vi.fn();
      manager.setCardClickHandler(handler);
      const card = { rank: 'A', suit: 'spades' };
      manager.displayHand([card], { animate: false });
      const sprite = mockScene._sprites[0];
      const down = sprite.on.mock.calls.find(([ev]) => ev === 'pointerdown')[1];
      down();
      expect(handler).toHaveBeenLastCalledWith(card, sprite, 'pointer');
      manager._activate(sprite);
      expect(handler).toHaveBeenLastCalledWith(card, sprite, 'keyboard');
    });
  });

  describe('clearHand', () => {
    it('destroys all hand sprites', () => {
      manager.displayHand(
        [
          { rank: 'A', suit: 'spades' },
          { rank: 'K', suit: 'hearts' },
        ],
        { animate: false }
      );

      const sprites = [...mockScene._sprites];
      manager.clearHand();

      sprites.forEach((sprite) => {
        expect(sprite.destroy).toHaveBeenCalled();
      });
      expect(manager.getHandCount()).toBe(0);
    });
  });

  describe('clearPlayed', () => {
    it('destroys all played card sprites', () => {
      manager._playedSprites[1] = { destroy: vi.fn() };
      manager._playedSprites[2] = { destroy: vi.fn() };

      manager.clearPlayed();

      expect(manager.getPlayedCount()).toBe(0);
    });
  });

  describe('clearAll', () => {
    it('clears both hand and played cards', () => {
      manager.displayHand([{ rank: 'A', suit: 'spades' }], { animate: false });
      manager._playedSprites[1] = { destroy: vi.fn() };

      manager.clearAll();

      expect(manager.getHandCount()).toBe(0);
      expect(manager.getPlayedCount()).toBe(0);
    });
  });

  describe('collectTrick', () => {
    it('animates cards to winner position', () => {
      const sprite1 = { destroy: vi.fn() };
      const sprite2 = { destroy: vi.fn() };
      manager._playedSprites[1] = sprite1;
      manager._playedSprites[2] = sprite2;

      manager.collectTrick(1);

      expect(mockScene.tweens.add).toHaveBeenCalled();
      // After tween completes, sprites should be destroyed
      expect(sprite1.destroy).toHaveBeenCalled();
      expect(sprite2.destroy).toHaveBeenCalled();
    });

    it('clears played sprites after collection', () => {
      manager._playedSprites[1] = { destroy: vi.fn() };
      manager.collectTrick(1);

      expect(manager.getPlayedCount()).toBe(0);
    });
  });
});

describe('CardManager hover', () => {
  let scene;
  let manager;
  let sprite;
  let handlers;

  beforeEach(() => {
    scene = createMockScene();
    scene.tweens.killTweensOf = vi.fn();
    // hover tweens do not complete instantly here: they are what is checked
    scene.tweens.add = vi.fn(() => ({}));
    manager = new CardManager(scene);
    manager.displayHand([{ suit: 'spades', rank: 'A' }, { suit: 'hearts', rank: '2' }], { animate: false });
    sprite = scene._sprites[0];
    handlers = Object.fromEntries(sprite.on.mock.calls.map(([event, fn]) => [event, fn]));
    scene.tweens.add.mockClear();
  });

  it('a legal card lifts with the hand cursor, after killing the previous hover tween', () => {
    sprite.setData('isLegal', true);
    handlers.pointerover();
    expect(scene.input.setDefaultCursor).toHaveBeenCalledWith('pointer');
    expect(scene.tweens.killTweensOf).toHaveBeenCalledWith(sprite);
    expect(scene.tweens.killTweensOf.mock.invocationCallOrder[0])
      .toBeLessThan(scene.tweens.add.mock.invocationCallOrder[0]);
    expect(scene.tweens.add.mock.calls[0][0].y).toBe(sprite.getData('baseY') - 20);
  });

  it('an illegal card shows no hand cursor and does not lift', () => {
    sprite.setData('isLegal', false);
    handlers.pointerover();
    expect(scene.input.setDefaultCursor).not.toHaveBeenCalledWith('pointer');
    expect(scene.tweens.add).not.toHaveBeenCalled();
  });

  it('pointerout settles a card that turned illegal while lifted', () => {
    sprite.setData('isLegal', false);
    sprite.y = sprite.getData('baseY') - 12; // mid-lift
    handlers.pointerout();
    expect(scene.input.setDefaultCursor).toHaveBeenCalledWith('default');
    expect(scene.tweens.killTweensOf).toHaveBeenCalledWith(sprite);
    expect(scene.tweens.add.mock.calls[0][0].y).toBe(sprite.getData('baseY'));
  });

  it('cards being dealt neither lift nor show the hand cursor', () => {
    manager._isDealing = true;
    sprite.setData('isLegal', true);
    handlers.pointerover();
    expect(scene.tweens.add).not.toHaveBeenCalled();
    expect(scene.input.setDefaultCursor).not.toHaveBeenCalledWith('pointer');
  });

  it('turning illegal while lifted stops the lift and drops the card back', () => {
    sprite.setData('isLegal', true);
    sprite.y = sprite.getData('baseY') - 20;
    sprite.setTint = vi.fn();
    sprite.clearTint = vi.fn();
    sprite.active = true;
    scene._sprites[1].setTint = vi.fn();
    scene._sprites[1].active = true;
    manager.updateCardLegality(() => true, false);
    expect(scene.tweens.killTweensOf).toHaveBeenCalledWith(sprite);
    expect(sprite.y).toBe(sprite.getData('baseY'));
    expect(scene.input.setDefaultCursor).toHaveBeenCalledWith('default');
  });

  it('turning illegal stops a lift that has not moved the card yet (keyboard focus handed over by a play)', () => {
    sprite.setData('isLegal', true);
    sprite.setTint = vi.fn();
    sprite.active = true;
    scene._sprites[1].setTint = vi.fn();
    scene._sprites[1].active = true;
    // the tween is queued, y is still baseY; Phaser's killTweensOf does not
    // find a tween added this frame, so its handle must be stopped
    const lift = { stop: vi.fn() };
    scene.tweens.add.mockReturnValueOnce(lift);
    manager._raiseCard(sprite);
    scene.tweens.killTweensOf.mockClear();
    manager.updateCardLegality(() => true, false);
    expect(lift.stop).toHaveBeenCalled();
    expect(scene.tweens.killTweensOf).toHaveBeenCalledWith(sprite);
    expect(sprite.y).toBe(sprite.getData('baseY'));
  });
});
