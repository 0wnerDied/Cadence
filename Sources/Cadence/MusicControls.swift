// The isolated WebKit world conveys media controls and timing only.
enum MusicControls {
  static let readiness = """
    if (location.origin !== 'https://music.youtube.com') return 'waiting';
    const nav = document.querySelector('ytmusic-nav-bar');
    if (!nav) return 'waiting';
    const visible = el => el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
    const guest = nav.querySelector('a[href*="/ServiceLogin"], a[href*="/signin"]');
    if (guest && visible(guest)) return 'guest';
    const signedIn = [...nav.querySelectorAll('ytmusic-settings-button img, #avatar-btn img, #avatar img')]
      .some(visible);
    const track = new URL(location.href).searchParams.get('v');
    return signedIn && track === id && document.querySelector('video.html5-main-video, audio')
      ? 'ready' : 'waiting';
    """

  // Install once per player document. Media events do not bubble, so
  // capture them even when the site replaces the underlying element.
  static let bindVolume = """
    if (location.origin !== 'https://music.youtube.com') throw Error();
    if (!globalThis.cadenceSetVolume) {
      const selector = 'video.html5-main-video, audio';
      let target;
      const apply = media => {
        if (Math.fround(media.volume) !== Math.fround(target)) media.volume = target;
      };
      const restore = event => {
        if (event.target instanceof HTMLMediaElement && event.target.matches(selector)) apply(event.target);
      };
      for (const event of ['volumechange', 'loadedmetadata', 'play', 'playing']) {
        document.addEventListener(event, restore, true);
      }
      globalThis.cadenceSetVolume = value => {
        target = value;
        document.querySelectorAll(selector).forEach(apply);
      };
    }
    globalThis.cadenceSetVolume(level);
    """

  static let attach = """
    if (location.origin !== 'https://music.youtube.com') return;
    const media = document.querySelector('video.html5-main-video, audio');
    const notify = (event, data = {}) => window.webkit.messageHandlers.cadencePlayback.postMessage({event, ...data});
    const isAd = () => !!media.closest('.ad-showing');
    let current = id;
    let resume = position;
    let last = -1;
    const timing = () => {
      const duration = media.duration;
      if (isAd() || !Number.isFinite(duration) || duration <= 0) return;
      const selected = new URL(location.href).searchParams.get('v');
      if (selected && selected !== current) {
        const bar = document.querySelector('ytmusic-player-bar');
        const title = bar?.querySelector('.title')?.innerText.trim();
        if (!title) return;
        current = selected;
        resume = 0;
        last = -1;
        notify('changed', {id: current, title, artist: bar.querySelector('.byline a')?.innerText.trim() ?? "",
          image: bar.querySelector('img')?.currentSrc ?? ""});
      }
      const seekable = media.seekable.length > 0;
      if (resume > 0 && seekable) {
        if (resume < duration) media.currentTime = resume;
        resume = 0;
      }
      if (Math.abs(media.currentTime - last) < 0.3) return;
      last = media.currentTime;
      notify('time', {elapsed: last, duration, seekable});
    };
    media.addEventListener('playing', () => {
      if (isAd()) notify('sponsored');
      notify('playing');
      timing();
    });
    media.addEventListener('pause', () => {
      if (!media.ended && !media.seeking) notify('pause');
    });
    media.addEventListener('waiting', () => { if (!media.paused) notify('waiting'); });
    media.addEventListener('ended', () => { if (!isAd()) notify('ended'); });
    media.addEventListener('error', () => notify('prompt'));
    for (const event of ['loadedmetadata', 'durationchange', 'timeupdate', 'seeked']) {
      media.addEventListener(event, timing);
    }
    timing();
    if (isAd()) notify('sponsored');
    if (media.paused) media.play().catch(() => notify('prompt'));
    else if (media.readyState >= 3) notify('playing');
    """

  static let command = """
    if (location.origin !== 'https://music.youtube.com') return;
    const media = document.querySelector('video.html5-main-video, audio');
    if (command === 'volume') {
      globalThis.cadenceSetVolume(value);
      return;
    }
    if (!media) throw Error();
    switch (command) {
      case 'play': await media.play(); break;
      case 'pause': media.pause(); break;
      case 'seek':
        if (!media.closest('.ad-showing') && media.seekable.length) media.currentTime = value;
        break;
    }
    """
}
