import { afterEach, describe, expect, it, vi } from 'vitest';
import { installMediaSessionHandlers, updateMediaSessionMetadata, updateMediaSessionPlaybackState } from './mediaSession';

let restore: (() => void) | null = null;

function installFakeSession() {
  const handlers = new Map<string, (() => void) | null>();
  const session = {
    metadata: null as unknown,
    playbackState: 'none',
    setActionHandler: vi.fn((action: string, handler: (() => void) | null) => { handlers.set(action, handler); }),
  };
  const descriptor = Object.getOwnPropertyDescriptor(navigator, 'mediaSession');
  Object.defineProperty(navigator, 'mediaSession', { configurable: true, writable: true, value: session });
  restore = () => {
    if (descriptor) Object.defineProperty(navigator, 'mediaSession', descriptor);
    else delete (navigator as unknown as Record<string, unknown>).mediaSession;
  };
  class FakeMetadata { title?: string; artist?: string; album?: string; constructor(init: { title?: string; artist?: string; album?: string }) { Object.assign(this, init); } }
  vi.stubGlobal('MediaMetadata', FakeMetadata);
  return { session, handlers };
}

afterEach(() => {
  restore?.();
  restore = null;
  vi.unstubAllGlobals();
});

describe('Media Session adapter', () => {
  it('wires play, pause and stop handlers and removes them on uninstall', () => {
    const { session, handlers } = installFakeSession();
    const onPlay = vi.fn();
    const onPause = vi.fn();
    const uninstall = installMediaSessionHandlers({ onPlay, onPause });
    expect(session.setActionHandler).toHaveBeenCalledWith('play', expect.any(Function));
    expect(session.setActionHandler).toHaveBeenCalledWith('pause', expect.any(Function));
    expect(session.setActionHandler).toHaveBeenCalledWith('stop', expect.any(Function));
    expect([...handlers.keys()].sort()).toEqual(['pause', 'play', 'stop']);
    handlers.get('play')?.();
    handlers.get('pause')?.();
    handlers.get('stop')?.();
    expect(onPlay).toHaveBeenCalledTimes(1);
    expect(onPause).toHaveBeenCalledTimes(2);
    uninstall();
    expect(handlers.get('play')).toBeNull();
    expect(handlers.get('pause')).toBeNull();
    expect(handlers.get('stop')).toBeNull();
  });

  it('updates metadata and playback state and tolerates unsupported actions', () => {
    const { session } = installFakeSession();
    session.setActionHandler.mockImplementationOnce(() => { throw new Error('unsupported'); });
    const uninstall = installMediaSessionHandlers({ onPlay: vi.fn(), onPause: vi.fn() });
    updateMediaSessionMetadata({ title: 'Quiet Train' });
    expect(session.metadata).toMatchObject({ title: 'Quiet Train', artist: 'Midnight FM', album: 'Live radio' });
    updateMediaSessionPlaybackState('playing');
    expect(session.playbackState).toBe('playing');
    updateMediaSessionMetadata(null);
    expect(session.metadata).toBeNull();
    updateMediaSessionPlaybackState('paused');
    expect(session.playbackState).toBe('paused');
    uninstall();
  });

  it('is a safe no-op when the browser has no Media Session', () => {
    const descriptor = Object.getOwnPropertyDescriptor(navigator, 'mediaSession');
    Object.defineProperty(navigator, 'mediaSession', { configurable: true, writable: true, value: undefined });
    try {
      const uninstall = installMediaSessionHandlers({ onPlay: vi.fn(), onPause: vi.fn() });
      expect(() => updateMediaSessionMetadata({ title: 'Quiet Train' })).not.toThrow();
      expect(() => updateMediaSessionPlaybackState('playing')).not.toThrow();
      expect(() => uninstall()).not.toThrow();
    } finally {
      if (descriptor) Object.defineProperty(navigator, 'mediaSession', descriptor);
      else delete (navigator as unknown as Record<string, unknown>).mediaSession;
    }
  });
});
