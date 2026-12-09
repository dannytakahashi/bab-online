/**
 * Card sprite management for Phaser.
 *
 * Handles card display, positioning, and animations.
 */

import { getCardImageKey, getCardDisplayName } from '../../utils/cards.js';
import { CARD_CONFIG, ANIMATION_CONFIG } from '../config.js';
import { sceneDelay, sceneTween } from '../TableDirector.js';
import { layoutOf, handPositions } from '../layout/computeTableLayout.js';
import { CARD_TEXTURE_KEY, SHADOW_MARGIN } from '../cards/CardAtlas.js';
import { SHADOW_FRAME } from '../cards/cardFaces.js';
import { motionMs, dealStaggerMs, EASE_EMPHASIZED } from '../../ui/motion.js';
import { MOTION, COLOR, hex } from '../../ui/tokens.js';
import { syncHand, offerTurnFocus, focusedHandKey } from '../../ui/handA11y.js';
import { refreshTableKeys } from '../../ui/tableKeys.js';

/**
 * An unplayable card's opaque dimming (the iOS app's: a 0.4 black blend,
 * 60 % brightness; a translucent card would show the pips beneath it).
 */
const DIM_TINT = hex(COLOR.card.dimTint);
/** The /help suggested card's halo (the gold of the bid sheet's ring). */
const SUGGEST_GOLD = hex(COLOR.gold);

/** The deal's wait at the trump, then each card's flight (cosmetic: motion tokens; instant under reduced motion). */
const DEAL_DELAY_MS = 200;
export const dealMs = () => motionMs(MOTION.slow * 2);

/**
 * CardManager handles all card-related sprite operations.
 */
export class CardManager {
  /**
   * @param {Phaser.Scene} scene - The Phaser scene
   */
  constructor(scene) {
    this._scene = scene;
    this._handSprites = [];
    this._playedSprites = {};
    this._onCardClick = null;
    this._isDealing = false; // Flag to prevent repositionHand during deal animation
    this._dealToken = 0;
  }

  /**
   * Set callback for card clicks.
   * @param {Function} callback - Called with (card, sprite)
   */
  setCardClickHandler(callback) {
    this._onCardClick = callback;
  }

  /**
   * Why a dimmed card can't be played, for the keyboard hand's message
   * (card => string or null; GameScene sets it from the client legality).
   */
  setIllegalReasonHandler(fn) {
    this._illegalReason = fn;
  }

  /**
   * The /help suggested card ({suit, rank}, or null for none): a gold halo
   * drawn on the table just behind its sprite (so it rises with the card on
   * hover or keyboard focus, and the cards on top of it cover it as they
   * cover the card), and "(suggested)" after its name (the keyboard hand,
   * ui/handA11y.js). Kept across a redraw of the same hand.
   */
  setSuggestedCard(card) {
    const key = card ? getCardImageKey(card) : null;
    if (key === (this._suggestedKey ?? null)) return;
    this._suggestedKey = key;
    this._syncSuggestGlow();
    this._syncA11y();
  }

  /** Start or stop the halo's per-frame follow of the suggested sprite. */
  _syncSuggestGlow() {
    const scene = this._scene;
    const on = !!this._suggestedKey && typeof scene?.add?.graphics === 'function' && !!scene.events?.on;
    if (on && !this._suggestFollow) {
      this._suggestFollow = () => this._placeSuggestGlow();
      scene.events.on('postupdate', this._suggestFollow);
    } else if (!on && this._suggestFollow) {
      scene.events?.off?.('postupdate', this._suggestFollow);
      this._suggestFollow = null;
    }
    this._placeSuggestGlow();
  }

  /**
   * Each frame while a card is suggested (after the tweens moved it): the
   * halo where the suggested sprite is now, one step under it in depth.
   * Hidden while that card is not in the hand (a redraw, played).
   */
  _placeSuggestGlow() {
    const sprite = this._suggestedKey ? this._spriteForKey(this._suggestedKey) : null;
    let g = this._suggestGlow;
    if (!sprite || !this._suggestFollow) {
      if (g && !this._suggestedKey) {
        g.destroy?.();
        this._suggestGlow = null;
      } else if (g) g.setVisible?.(false);
      return;
    }
    if (!g || g.active === false) {
      g = this._scene.add.graphics();
      this._suggestGlow = g;
      g._drawnFor = null;
    }
    const w = sprite.displayWidth ?? sprite.width ?? 0;
    const h = sprite.displayHeight ?? sprite.height ?? 0;
    const size = `${Math.round(w)}x${Math.round(h)}`;
    if (g._drawnFor !== size) {
      g._drawnFor = size;
      g.clear?.();
      const r = w * 24 / 300; // the card face's corner (the focus ring's)
      // a soft outer glow, then the ring itself
      for (const [pad, width, a] of [[9, 6, 0.18], [6, 4, 0.32], [3, 3, 1]]) {
        g.lineStyle(width, SUGGEST_GOLD, a);
        g.strokeRoundedRect(-w / 2 - pad, -h / 2 - pad, w + 2 * pad, h + 2 * pad, r + pad);
      }
    }
    g.setPosition(sprite.x, sprite.y);
    g.setRotation?.(sprite.rotation ?? 0);
    g.setDepth((sprite.depth ?? 0) - 0.25);
    g.setVisible?.(sprite.visible !== false);
  }

  /** The suggested card's key (getCardImageKey), or null. */
  suggestedCardKey() {
    return this._suggestedKey ?? null;
  }

  /**
   * A hand card was chosen (the pointer's pointerdown and the keyboard
   * hand's click alike). `via` is 'pointer' for the pointer's, so the
   * handler can tell a double-click's second press from a keyboard choice.
   */
  _activate(sprite, via = 'keyboard') {
    if (this._onCardClick && sprite) this._onCardClick(sprite.getData('card'), sprite, via);
  }

  /** The hand sprite of a card key (getCardImageKey), or null. */
  _spriteForKey(key) {
    return this._handSprites.find((s) => s?.active !== false && getCardImageKey(s.getData('card')) === key) || null;
  }

  /**
   * Mirror the hand into the HUD's keyboard / screen reader toolbar
   * (ui/handA11y.js): one button per card over its visible strip, dimmed
   * cards aria-disabled. Every change to the hand or its legality calls it.
   */
  _syncA11y(opts) {
    // the mirror never takes the table down with it
    try {
      this._syncA11yNow(opts);
    } catch (e) {
      console.warn('keyboard hand sync failed', e);
    }
  }

  _syncA11yNow({ redraw = false } = {}) {
    const sprites = this._handSprites.filter((s) => s && s.active !== false && s.getData('card'));
    // nothing playable any more (my turn ended, my card is on its way): the
    // card the keyboard had in front goes back into the fan
    if (this._frontSprite && (this._playSent || !sprites.some((s) => s.getData('isLegal')))) {
      this._restoreDepth(this._frontSprite);
    }
    const L = this.layout();
    const card = L?.hand?.card;
    if (!card && sprites.length) return;
    const pos = this.calculateHandPositions(sprites.length);
    syncHand({
      cards: sprites.map((s, i) => {
        const c = s.getData('card');
        const left = pos[i].x - card.w / 2;
        // the strip the next card leaves visible (rightmost cards sit on top)
        const right = i < sprites.length - 1 ? pos[i + 1].x - card.w / 2 : left + card.w;
        const key = getCardImageKey(c);
        return {
          key,
          label: getCardDisplayName(c),
          legal: !this._playSent && !!s.getData('isLegal'),
          suggested: !!this._suggestedKey && key === this._suggestedKey,
          rect: { x: left, y: pos[i].y - card.h / 2, w: Math.max(1, right - left), h: card.h },
        };
      }),
      cardW: card?.w ?? 0,
      cardH: card?.h ?? 0,
      lift: L?.hand?.lift ?? 0,
      redraw,
      onActivate: (key) => this._activate(this._spriteForKey(key)),
      onFocusCard: (key) => this._raiseFocused(key),
      onBlurCard: (key) => {
        const sprite = this._spriteForKey(key);
        if (sprite) this._lowerCard(sprite);
      },
      // a dimmed card from the keyboard: the same refusal as the pointer's
      // click (GameScene's handler shows the toast)
      onRefuse: (key) => {
        const sprite = this._spriteForKey(key);
        if (!sprite || !this._onCardClick) return false;
        this._activate(sprite);
        return true;
      },
      reasonFor: (key) => {
        const sprite = this._spriteForKey(key);
        return sprite ? this._illegalReason?.(sprite.getData('card')) ?? null : null;
      },
    });
    // the keyboard-mode pill follows my turn (ui/tableKeys.js)
    refreshTableKeys();
  }

  /**
   * The keyboard's focused card comes in front of the whole hand while it is
   * my turn to play (owner 2026-12-08), and a playable one also rises as a
   * hovered one does; an unplayable one stays on the hand line.
   */
  _raiseFocused(key = focusedHandKey()) {
    const sprite = key ? this._spriteForKey(key) : null;
    // my card is on its way (extractCard): the neighbour that takes the
    // keyboard's focus stays as it is, though the hand is not dimmed yet
    if (!sprite || this._playSent || this._isDealing) return;
    // off turn and in bidding (no card playable) nothing is highlighted
    if (!this._handSprites.some((s) => s?.active !== false && s.getData('isLegal'))) return;
    // in front before the lift, so the shadow sits right under the card
    this._bringToFront(sprite);
    if (sprite.getData('isLegal')) this._raiseCard(sprite);
  }

  /** The keyboard's focused card over every other card of the hand. */
  _bringToFront(sprite) {
    if (this._frontSprite && this._frontSprite !== sprite) this._restoreDepth(this._frontSprite);
    this._frontSprite = sprite;
    sprite.setDepth?.(CARD_CONFIG.Z_INDEX.HAND + this._handSprites.length + 1);
    // in front it would take the clicks meant for the cards to its right:
    // its hit area shrinks to the strip the fan leaves it, so a click lands
    // on the same card as before
    const next = this._handSprites[this._handSprites.indexOf(sprite) + 1];
    const area = sprite.input?.hitArea;
    if (area && next) area.width = Math.max(1, (next.x - sprite.x) / (sprite.scaleX || 1));
  }

  /** Back to its place in the fan (only the card _bringToFront raised). */
  _restoreDepth(sprite) {
    if (this._frontSprite !== sprite) return;
    this._frontSprite = null;
    if (sprite.input?.hitArea) sprite.input.hitArea.width = sprite.width;
    const index = this._handSprites.indexOf(sprite);
    // a card that left the hand (played) takes its depth from the trick
    if (index !== -1 && sprite.active !== false) sprite.setDepth?.(CARD_CONFIG.Z_INDEX.HAND + index);
  }

  /**
   * Get card texture key for atlas.
   * @param {Object} card - Card object
   * @returns {string} Atlas frame key
   */
  getTextureKey(card) {
    return getCardImageKey(card);
  }

  /** The table layout this manager draws with. */
  layout() {
    return layoutOf(this._scene);
  }

  /**
   * Hand card positions: the layout's hand box, centred, at its spacing
   * (closer when the box is too narrow for the hand).
   *
   * @param {number} cardCount - Number of cards
   * @returns {Array} Array of { x, y } positions
   */
  calculateHandPositions(cardCount) {
    return handPositions(this.layout(), cardCount);
  }

  /** The hand's sprite scale (CARD_CONFIG.SCALE times the layout's s). */
  handScale() {
    return this.layout().hand?.card.scale ?? CARD_CONFIG.SCALE;
  }

  /** How far a hovered card lifts. */
  _lift() {
    return this.layout().hand?.lift ?? 20;
  }

  /**
   * Display cards in hand.
   *
   * @param {Array} cards - Array of card objects
   * @param {Object} options - Display options
   * @param {boolean} options.animate - Whether to animate dealing
   */
  displayHand(cards, { animate = true } = {}) {
    // Clear existing hand. The keyboard hand syncs once, with the new cards:
    // a render redrawing the same hand keeps its buttons, so focus stays put
    this.clearHand({ sync: false });

    if (!cards || cards.length === 0) {
      this._syncA11y();
      return;
    }

    const scene = this._scene;

    // Set dealing flag to prevent repositionHand from interrupting animation
    // (a later displayHand owns it: the token keeps an older deal's timer
    // from clearing it early, webclient-17)
    this._isDealing = !!animate;
    const dealToken = ++this._dealToken;

    const positions = this.calculateHandPositions(cards.length);

    cards.forEach((card, index) => {
      const pos = positions[index];
      const sprite = this._createCardSprite(card, pos.x, pos.y, animate, index);
      sprite.setData('card', card);
      sprite.setData('index', index);
      sprite.setData('baseY', pos.y); // Store target Y for hover effects
      sprite.setData('isLegal', true); // Default to legal, updateCardLegality will correct this

      // Set index-based depth so rightmost cards are on top
      // Higher depth = checked first for input, so overlapping cards work correctly
      sprite.setDepth(CARD_CONFIG.Z_INDEX.HAND + index);

      // The hit area is the visible card: the atlas frame has no padding,
      // so it is the whole frame (cards/CardAtlas.js)
      const hitArea = new Phaser.Geom.Rectangle(0, 0, sprite.width, sprite.height);
      sprite.setInteractive(hitArea, Phaser.Geom.Rectangle.Contains);
      this._setupCardInteraction(sprite);
      // a watched seat's hand (the over-the-shoulder view): shown, never played
      if (this._readOnly) {
        sprite.disableInteractive();
        sprite.setData('isLegal', false);
      }

      this._handSprites.push(sprite);
    });
    this._syncA11y();

    // Schedule a reposition after deal animation completes to handle container resize timing
    // This ensures cards are positioned correctly even if container width changes
    // Delay must be longer than base delay (200ms) + the deal tween + the stagger (motion tokens)
    const animationDelay = animate ? DEAL_DELAY_MS + dealMs() + (cards.length * dealStaggerMs()) + 100 : 50;
    // Without the deal animation it only re-reads the layout (snapSafe: a
    // relayout need not fast-forward for it)
    sceneDelay(scene, animationDelay, () => {
      if (dealToken !== this._dealToken) return;
      this._isDealing = false; // Clear dealing flag so resize can work again
      // (which raises a card focused during the deal, now it has landed)
      this.repositionHand();
    }, { snapSafe: !animate });
  }

  /**
   * Create a card sprite.
   */
  _createCardSprite(card, x, y, animate = false, index = 0) {
    const scene = this._scene;
    const textureKey = this.getTextureKey(card);
    const { Z_INDEX } = CARD_CONFIG;
    const SCALE = this.handScale();

    let sprite;
    if (animate) {
      // Start from trump card's actual position (if it exists)
      // This ensures we use the same position regardless of container resize timing
      let startX, startY;
      if (scene.tableCardSprite) {
        startX = scene.tableCardSprite.x;
        startY = scene.tableCardSprite.y;
      } else {
        // Else the trump's place in the layout
        ({ x: startX, y: startY } = this.layout().trump);
      }

      sprite = scene.add.sprite(startX, startY, CARD_TEXTURE_KEY, textureKey);
      sprite.setScale(SCALE);
      sprite.setDepth(Z_INDEX.HAND + index);
      sprite.setAlpha(0); // Start invisible to avoid position glitch during delay

      // Animate to position with staggered delay (750ms to match opponents)
      // Add base delay so cards are visible at trump position first
      // Use explicit from/to values to ensure starting position is correct
      sceneTween(scene, {
        targets: sprite,
        x: { from: startX, to: x },
        y: { from: startY, to: y },
        alpha: { from: 1, to: 1 }, // Reveal card when tween starts
        duration: dealMs(),
        ease: EASE_EMPHASIZED,
        delay: DEAL_DELAY_MS + (index * dealStaggerMs()),
      });
    } else {
      sprite = scene.add.sprite(x, y, CARD_TEXTURE_KEY, textureKey);
      sprite.setScale(SCALE);
      sprite.setDepth(Z_INDEX.HAND);
    }

    return sprite;
  }

  /**
   * Set up hover and click interactions for a card.
   */
  _setupCardInteraction(sprite) {
    const scene = this._scene;

    sprite.on('pointerover', () => {
      // The deal tween owns the card until it lands; an illegal card neither
      // lifts nor shows the hand cursor (it can't be played)
      if (this._isDealing || !sprite.getData('isLegal')) return;
      scene.input.setDefaultCursor('pointer');
      this._raiseCard(sprite);
    });

    sprite.on('pointerout', () => {
      // Reset cursor
      scene.input.setDefaultCursor('default');
      // the keyboard's focused card stays up
      if (focusedHandKey() === getCardImageKey(sprite.getData('card'))) return;
      this._lowerCard(sprite);
    });

    sprite.on('pointerdown', () => this._activate(sprite, 'pointer'));
  }

  /** Lift a card (hover, or keyboard focus) with its soft shadow. */
  _raiseCard(sprite) {
    const scene = this._scene;
    // Use stored baseY which is set after positioning is complete
    const baseY = sprite.getData('baseY') ?? sprite.y;
    // Quick in/out hovers queued competing tweens (the card could end up
    // stuck raised): only the newest hover tween runs
    this._stopLift(sprite);
    sprite.setData('liftTween', sceneTween(scene, {
      targets: sprite,
      y: baseY - this._lift(),
      duration: motionMs('fast'),
      ease: EASE_EMPHASIZED,
    }));
    // the raised state: the lift plus a soft shadow under the card
    this._showRaise(sprite, baseY);
    // Keep index-based depth - card stays partially behind cards to its right
  }

  /** Settle a card back on the hand line (hover out, focus out). */
  _lowerCard(sprite) {
    const scene = this._scene;
    this._hideRaise(sprite);
    this._restoreDepth(sprite);
    if (this._isDealing) return;

    // Always settle back to baseY: a card that turned illegal while lifted
    // must not stay up
    const baseY = sprite.getData('baseY') ?? sprite.y;
    this._stopLift(sprite);
    if (sprite.y === baseY) return;
    sprite.setData('liftTween', sceneTween(scene, {
      targets: sprite,
      y: baseY,
      duration: motionMs('fast'),
      ease: EASE_EMPHASIZED,
    }));
  }

  /**
   * Stop a card's lift or settle, started or not: killTweensOf only finds
   * tweens the manager has activated, and one added this frame (a lift on
   * the keyboard's focus, then the hand dimmed in the same task) is still
   * queued, so the held handle is stopped too.
   */
  _stopLift(sprite) {
    const held = sprite.getData?.('liftTween');
    if (held) {
      held.stop?.();
      sprite.setData('liftTween', null);
    }
    this._scene.tweens?.killTweensOf?.(sprite);
  }

  /**
   * The raised card's soft shadow (the atlas's shadow frame): under the
   * hovered card, a little below its lifted position, fading in.
   */
  _showRaise(sprite, baseY) {
    const scene = this._scene;
    if (typeof scene.add?.image !== 'function') return;
    const L = this.layout();
    if (!L.hand) return;
    let shadow = this._raiseShadow;
    if (!shadow || shadow.active === false) {
      shadow = scene.add.image(sprite.x, baseY, CARD_TEXTURE_KEY, SHADOW_FRAME);
      this._raiseShadow = shadow;
    }
    // the frame's blurred card is inset by its margin: scale it up to the card
    const k = 1 / (1 - 2 * SHADOW_MARGIN);
    shadow.setScale(L.card.hand.scale * k * 1.04);
    shadow.setPosition(sprite.x, baseY - L.hand.lift * 0.55);
    shadow.setDepth((sprite.depth ?? 0) - 0.5);
    shadow.setAlpha(0);
    this._raiseOwner = sprite;
    sceneTween(scene, { targets: shadow, alpha: 1, duration: motionMs('fast'), ease: EASE_EMPHASIZED });
  }

  /** Drop the raised card's shadow (of `sprite`, or whichever card has it). */
  _hideRaise(sprite = null) {
    if (sprite && this._raiseOwner !== sprite) return;
    const shadow = this._raiseShadow;
    this._raiseShadow = null;
    this._raiseOwner = null;
    if (shadow && shadow.active !== false) {
      this._scene.tweens?.killTweensOf?.(shadow);
      shadow.destroy?.();
    }
  }

  /**
   * Animate playing a card to the table.
   *
   * @param {Object} card - Card being played
   * @param {number} position - Player position (1-4)
   * @param {number} targetX - Target X position
   * @param {number} targetY - Target Y position
   */
  playCard(card, position, targetX, targetY) {
    // Find and remove card from hand
    const spriteIndex = this._handSprites.findIndex((s) => {
      const c = s.getData('card');
      return c.suit === card.suit && c.rank === card.rank;
    });

    if (spriteIndex === -1) {
      // Card not in hand - create new sprite for opponent play
      const sprite = this._scene.add.sprite(
        targetX,
        targetY,
        CARD_TEXTURE_KEY,
        this.getTextureKey(card)
      );
      sprite.setScale(this.layout().card.trick.scale);
      sprite.setDepth(CARD_CONFIG.Z_INDEX.PLAYED_CARDS);
      this._playedSprites[position] = sprite;
      return;
    }

    // Remove from hand array
    const sprite = this._handSprites.splice(spriteIndex, 1)[0];
    this._syncA11y();

    // Animate to table position
    sceneTween(this._scene, {
      targets: sprite,
      x: targetX,
      y: targetY,
      duration: ANIMATION_CONFIG.CARD_PLAY,
      ease: EASE_EMPHASIZED,
      onComplete: () => {
        sprite.setDepth(CARD_CONFIG.Z_INDEX.PLAYED_CARDS);
      },
    });

    this._playedSprites[position] = sprite;
  }

  /**
   * Collect cards from table (after trick complete).
   *
   * @param {number} winnerPosition - Winning player position
   */
  collectTrick(winnerPosition) {
    const scene = this._scene;
    // the canvas in CSS px (the layout's; the backing store is x DPR)
    const { w, h } = this.layout();

    // Get winner's edge position
    const targets = {
      1: { x: w / 2, y: h + 100 },
      2: { x: -100, y: h / 2 },
      3: { x: w / 2, y: -100 },
      4: { x: w + 100, y: h / 2 },
    };

    const target = targets[winnerPosition];

    // Animate all played cards to winner
    Object.values(this._playedSprites).forEach((sprite) => {
      sceneTween(scene, {
        targets: sprite,
        x: target.x,
        y: target.y,
        alpha: 0,
        duration: ANIMATION_CONFIG.CARD_COLLECT,
        ease: EASE_EMPHASIZED,
        onComplete: () => {
          sprite.destroy();
        },
      });
    });

    this._playedSprites = {};
  }

  /**
   * Clear all hand sprites.
   */
  clearHand({ sync = true, redraw = false } = {}) {
    this._hideRaise();
    this._dealToken++;
    this._isDealing = false;
    this._handSprites.forEach((sprite) => {
      if (sprite && sprite.destroy) {
        sprite.destroy();
      }
    });
    this._handSprites = [];
    this._frontSprite = null;
    this._playSent = false;
    if (sync) this._syncA11y({ redraw });
  }

  /**
   * Clear all played card sprites.
   */
  clearPlayed() {
    Object.values(this._playedSprites).forEach((sprite) => {
      if (sprite && sprite.destroy) {
        sprite.destroy();
      }
    });
    this._playedSprites = {};
  }

  /**
   * Clear all card sprites.
   * @param {Object} [o]
   * @param {boolean} [o.redraw] - a render draws the table again at once
   *   (the keyboard hand puts focus back on the same card)
   */
  clearAll({ redraw = false } = {}) {
    this.clearHand({ redraw });
    this.clearPlayed();
  }

  /**
   * Get hand sprite count.
   */
  getHandCount() {
    return this._handSprites.length;
  }

  /**
   * Get played card count.
   */
  getPlayedCount() {
    return Object.keys(this._playedSprites).length;
  }

  /**
   * Get hand sprites array (for external updates).
   */
  getHandSprites() {
    return this._handSprites;
  }

  /**
   * Update card tinting based on legality.
   *
   * @param {Function} legalityChecker - Function that takes a card and returns boolean
   * @param {boolean} canPlay - Whether the player can currently play a card
   */
  updateCardLegality(legalityChecker, canPlay = true) {
    // the table's own word on my turn replaces "my card is on its way"
    this._playSent = false;
    this._handSprites.forEach((sprite) => {
      if (!sprite || !sprite.active) return;

      const card = sprite.getData('card');
      if (!card) return;

      const wasLegal = sprite.getData('isLegal');

      // a read-only hand (setReadOnly): bright, never playable
      if (this._readOnly) {
        sprite.clearTint();
        sprite.setData('isLegal', false);
        return;
      }

      // If player can't play, dim all cards
      if (!canPlay) {
        sprite.setTint(DIM_TINT);
        sprite.setData('isLegal', false);
        // Reset position if card was hovered when becoming illegal
        if (wasLegal) this._settleIllegal(sprite);
        return;
      }

      // Check legality
      const isLegal = legalityChecker ? legalityChecker(card) : true;

      if (isLegal) {
        sprite.clearTint();
        sprite.setData('isLegal', true);
      } else {
        sprite.setTint(DIM_TINT);
        sprite.setData('isLegal', false);
        // Reset position if card was hovered when becoming illegal
        if (wasLegal) this._settleIllegal(sprite);
      }
    });
    this._syncA11y();
    // my turn to play opens: the keyboard hand takes focus if it is free to
    // (never from chat or another control: ui/handA11y.js). Only on the
    // change: a render that redraws the same turn leaves focus where it is
    const opened = canPlay && !this._wasPlayable;
    this._wasPlayable = !!canPlay;
    if (canPlay && this._handSprites.some((s) => s?.active !== false && s.getData('isLegal'))) {
      if (!(opened && offerTurnFocus())) this._raiseFocused();
    }
  }

  /**
   * A card that just turned illegal drops back to the hand line (stopping a
   * hover lift still in flight) and loses the hand cursor if it was hovered.
   */
  _settleIllegal(sprite) {
    const baseY = sprite.getData('baseY');
    this._hideRaise(sprite);
    this._restoreDepth(sprite);
    if (baseY === undefined || this._isDealing) return;
    // a lift that has only just started (the keyboard's focus moved to this
    // card as the one beside it was played) has not moved the card yet: stop
    // it all the same, or it carries the dimmed card up and leaves it there
    this._stopLift(sprite);
    if (sprite.y !== baseY) {
      sprite.y = baseY;
      this._scene.input?.setDefaultCursor?.('default');
    }
  }

  /**
   * Set all cards to a specific tint.
   */
  setAllTint(tintColor = DIM_TINT) {
    this._handSprites.forEach((sprite) => {
      if (sprite && sprite.active) {
        sprite.setTint(tintColor);
        sprite.setData('isLegal', false);
      }
    });
    this._syncA11y();
  }

  /**
   * Clear tint from all cards.
   */
  clearAllTint() {
    this._handSprites.forEach((sprite) => {
      if (sprite && sprite.active) {
        sprite.clearTint();
        sprite.setData('isLegal', true);
      }
    });
    this._syncA11y();
  }

  /**
   * A read-only hand (the over-the-shoulder view: the watched seat's cards):
   * drawn bright, never interactive or playable, whatever the legality
   * updates say; off again for my own hand.
   * @param {boolean} on
   */
  setReadOnly(on) {
    this._readOnly = !!on;
    if (!on) return;
    this._handSprites.forEach((sprite) => {
      if (!sprite || !sprite.active) return;
      sprite.disableInteractive();
      sprite.clearTint();
      sprite.setData('isLegal', false);
    });
    this._syncA11y();
  }

  /** Is the hand read-only (setReadOnly)? */
  isReadOnly() {
    return !!this._readOnly;
  }

  /**
   * Enable or disable all card interaction (for spectator/lazy mode).
   * @param {boolean} enabled - Whether cards should be interactive
   */
  setInteractive(enabled) {
    this._interactionDisabled = !enabled;
    this._handSprites.forEach((sprite) => {
      if (!sprite || !sprite.active) return;
      if (enabled) {
        sprite.setInteractive();
      } else {
        sprite.disableInteractive();
        sprite.setTint(DIM_TINT);
        sprite.setData('isLegal', false);
      }
    });
    this._syncA11y();
  }

  /**
   * Reposition hand cards (for resize handling).
   */
  repositionHand() {
    // the keyboard hand's strips follow the layout even mid-deal
    this._syncA11y();
    // Skip repositioning during deal animation to prevent snapping cards to final position
    if (this._isDealing) return;
    if (!this._handSprites.length) return;
    this._hideRaise();

    const positions = this.calculateHandPositions(this._handSprites.length);
    const scale = this.handScale();

    this._handSprites.forEach((sprite, index) => {
      if (sprite && sprite.active) {
        // a hover lift in flight would land at the old line
        this._stopLift(sprite);
        sprite.x = positions[index].x;
        sprite.y = positions[index].y;
        sprite.setScale?.(scale);
        // Update baseY for hover effect
        sprite.setData('baseY', positions[index].y);
        // Maintain index-based depth
        sprite.setDepth(CARD_CONFIG.Z_INDEX.HAND + index);
      }
    });
    // the snap dropped every lift: the keyboard's focused card goes back up
    // (its ring stays raised while it is focused)
    this._raiseFocused();
  }

  /**
   * Remove a specific card from hand by card data.
   */
  removeCard(card) {
    const index = this._handSprites.findIndex((s) => {
      const c = s.getData('card');
      return c && c.suit === card.suit && c.rank === card.rank;
    });

    if (index !== -1) {
      const sprite = this._handSprites.splice(index, 1)[0];
      if (sprite && sprite.destroy) {
        sprite.destroy();
      }
      this._syncA11y();
      return true;
    }
    return false;
  }

  /**
   * Extract a card sprite from hand without destroying it.
   * Used for animating the card to the play area.
   * @param {Object} card - Card data to find
   * @returns {Phaser.GameObjects.Sprite|null} The sprite, or null if not found
   */
  extractCard(card) {
    const index = this._handSprites.findIndex((s) => {
      const c = s.getData('card');
      return c && c.suit === card.suit && c.rank === card.rank;
    });

    if (index !== -1) {
      const sprite = this._handSprites.splice(index, 1)[0];
      this._hideRaise(sprite);
      if (this._frontSprite === sprite) {
        this._frontSprite = null;
        if (sprite.input?.hitArea) sprite.input.hitArea.width = sprite.width;
      }
      // my card is leaving for the trick: until the next legality update the
      // keyboard hand has nothing playable (no ring, no lift on the card
      // that takes the focus)
      this._playSent = true;
      this._syncA11y();
      return sprite;
    }
    return null;
  }

  /**
   * Add turn glow to the player's hand border.
   * Uses CSS class on the handBorderDom element for resize-safe glow.
   */
  addTurnGlow() {
    const borderDom = document.getElementById('handBorderDom');
    if (borderDom) {
      borderDom.classList.add('turn-glow');
      console.log('🟫 Added CSS turn glow to hand border.');
    }
  }

  /**
   * Remove turn glow from the player's hand border.
   */
  removeTurnGlow() {
    const borderDom = document.getElementById('handBorderDom');
    if (borderDom) {
      borderDom.classList.remove('turn-glow');
      console.log('🚫 Removed CSS turn glow from hand border.');
    }
  }

  /**
   * Update player turn glow based on current turn.
   *
   * @param {number} currentTurn - The position (1-4) of the current turn
   * @param {number} playerPosition - The player's position (1-4)
   */
  updatePlayerTurnGlow(currentTurn, playerPosition) {
    if (currentTurn === playerPosition) {
      this.addTurnGlow();
    } else {
      this.removeTurnGlow();
    }
  }
}
