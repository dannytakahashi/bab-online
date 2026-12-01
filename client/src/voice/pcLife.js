/**
 * Closing an RTCPeerConnection and the promises still pending on it. A
 * browser drops the pending operations of a closed connection: their
 * promises NEVER settle (the WebRTC spec's "if connection.[[IsClosed]],
 * abort these steps"; Chromium 156, measured 2026-11-30: createOffer,
 * createAnswer, setLocalDescription, setRemoteDescription, a rollback and
 * addIceCandidate hang; replaceTrack, setParameters and getStats settle
 * there, though the spec lets replaceTrack hang as well). So whatever waits
 * in a queue or a loop for such a promise is stuck for good unless the
 * close itself ends the wait.
 */

const lives = new WeakMap(); // pc -> {closed, ends: Set<() => void>}

function lifeOf(pc) {
  let life = lives.get(pc);
  if (!life) lives.set(pc, life = { closed: false, ends: new Set() });
  return life;
}

/** What untilClosed resolves to when the connection was closed first. */
export const PC_CLOSED = Symbol('pc closed');

/**
 * `promise`'s outcome, or PC_CLOSED as soon as closePc(pc) runs, whichever
 * comes first (a settlement after that is swallowed). No Promise.race with
 * one long-lived promise: that would keep every wait of the call in memory.
 */
export function untilClosed(pc, promise) {
  const life = lifeOf(pc);
  return new Promise((resolve, reject) => {
    const end = () => resolve(PC_CLOSED);
    if (life.closed) end();
    else life.ends.add(end);
    Promise.resolve(promise).then(
      (v) => { life.ends.delete(end); resolve(v); },
      (err) => { life.ends.delete(end); reject(err); },
    );
  });
}

/** Close the connection (the one way to) and end every untilClosed wait on it now. */
export function closePc(pc) {
  const life = lifeOf(pc);
  life.closed = true;
  try {
    if (pc.signalingState !== 'closed') pc.close();
  } finally {
    const ends = [...life.ends];
    life.ends.clear();
    for (const end of ends) end();
  }
}
