(() => {
  const standalone = window.matchMedia('(display-mode: standalone)').matches || window.matchMedia('(display-mode: fullscreen)').matches || navigator.standalone === true;
  const initial = document.getElementById('pwa-launch');
  if (!standalone || !initial) { initial?.remove(); return; }
  const template = initial.cloneNode(true), script = new URL(document.currentScript.src), base = new URL('.', script);
  const build = script.searchParams.get('build') || 'cinema-1', duration = 7600;
  const asset = file => { const url = new URL(file, base); url.searchParams.set('build', build); return url.href; };
  let ready = Boolean(window.__GALAXY_APP_READY__), active = false, hiddenAt = 0, release = () => {}, resume = () => {};
  const selectSource = async () => {
    const pixels = Math.max(window.innerWidth || 0, window.screen?.width || 0) * (window.devicePixelRatio || 1);
    if (pixels >= 3840 && navigator.mediaCapabilities?.decodingInfo) {
      try {
        const capability = await navigator.mediaCapabilities.decodingInfo({ type: 'file', video: { contentType: 'video/mp4; codecs="avc1.42C03E"', width: 7680, height: 4320, bitrate: 12000000, framerate: 25 }, audio: { contentType: 'audio/mp4; codecs="mp4a.40.2"', channels: '2', bitrate: 192000, samplerate: 48000 } });
        if (capability.supported && capability.smooth) return 'galaxy-launch-8k.mp4';
      } catch { /* The compatible rendition carries the same reconstructed curves and audio. */ }
    }
    return 'galaxy-launch.mp4';
  };
  const start = () => {
    if (active || window.__GALAXY_MEETING_ACTIVE__) return;
    const overlay = document.getElementById('pwa-launch') || template.cloneNode(true);
    if (!overlay.isConnected) document.body.appendChild(overlay);
    active = true; document.documentElement.classList.add('pwa-launching');
    const video = overlay.querySelector('video'), motion = overlay.querySelector('.pwa-motion'), status = overlay.querySelector('.pwa-status');
    const previous = document.activeElement;
    const startedAt = Date.now();
    let mode = 'loading', finished = false, closing = false, loadTimer, motionTimer, endTimer, watchdog, compatible = false;
    const setMode = value => { mode = value; overlay.setAttribute('data-mode', value); };
    setMode('loading');
    const complete = () => { if (finished) return; finished = true; clearTimeout(loadTimer); clearTimeout(motionTimer); clearTimeout(endTimer); status.textContent = 'Preparando tu espacio'; release(); };
    const slowTimer = setTimeout(() => { if (finished && !ready) status.textContent = 'Conectando con tu espacio. Un momento más…'; }, 15000);
    release = (force = false) => {
      // A fast backend cannot shorten the video or the automatically animated vector rendition.
      if ((!ready && !force) || !finished || closing) return;
      closing = true; [slowTimer,watchdog,loadTimer,motionTimer,endTimer].forEach(clearTimeout); overlay.classList.add('is-leaving');
      setTimeout(() => { video.pause(); overlay.remove(); document.documentElement.classList.remove('pwa-launching'); active = false; if (previous?.isConnected) previous.focus({ preventScroll: true }); }, 350);
    };
    // Media events and a backend response are never allowed to lock navigation indefinitely.
    watchdog = setTimeout(() => { complete(); release(true); }, 20000);
    const inlineMotion = () => {
      if (finished || closing || mode === 'inline') return;
      clearTimeout(motionTimer); clearTimeout(endTimer); setMode('inline'); endTimer = setTimeout(complete, duration);
    };
    const vectorMotion = () => {
      if (finished || closing || ['vector', 'vector-loading', 'inline'].includes(mode)) return;
      setMode('vector-loading'); video.pause(); clearTimeout(loadTimer);clearTimeout(endTimer);endTimer=undefined;
      motion.addEventListener('load', () => { if (mode !== 'vector-loading') return; clearTimeout(motionTimer); setMode('vector'); endTimer = setTimeout(complete, duration); }, { once: true });
      motion.addEventListener('error', inlineMotion, { once: true });
      motion.src = asset('galaxy-launch-motion.svg');
      motionTimer = setTimeout(inlineMotion, 2500);
    };
    const setMuted = muted => { video.muted = muted; video.defaultMuted = muted; if (muted) video.setAttribute('muted', ''); else video.removeAttribute('muted'); };
    const play = async () => {
      try {
        setMuted(false); await video.play();
      } catch {
        if (finished || closing || ['vector', 'vector-loading', 'inline'].includes(mode)) return;
        // Installed Chrome PWAs can allow the embedded audio. Other browsers may require silence.
        try { setMuted(true); await video.play(); } catch { vectorMotion(); }
      }
    };
    resume = () => { if (Date.now()-startedAt >= 20000) { complete();release(true);return; } if (!finished && mode === 'video' && video.paused && !video.ended) play(); };
    const loadVideo = file => {
      if (finished || closing || ['vector', 'vector-loading', 'inline'].includes(mode)) return;
      setMode('loading'); clearTimeout(loadTimer); loadTimer = setTimeout(vectorMotion, 4000);
      compatible = file === 'galaxy-launch.mp4';
      video.src = asset(file); video.load(); play();
    };
    video.addEventListener('playing', () => {
      if (finished || closing || ['vector', 'vector-loading', 'inline'].includes(mode)) { video.pause(); return; }
      clearTimeout(loadTimer); setMode('video');
      if (!endTimer) endTimer = setTimeout(complete, duration + 1200);
    });
    video.addEventListener('waiting', () => { clearTimeout(loadTimer); loadTimer = setTimeout(vectorMotion, 4000); });
    video.addEventListener('ended', () => { if (mode === 'video') complete(); }, { once: true });
    video.addEventListener('pause', () => { if (mode === 'video' && !finished && !video.ended && document.visibilityState === 'visible') vectorMotion(); });
    video.addEventListener('error', () => { if (!compatible) loadVideo('galaxy-launch.mp4'); else vectorMotion(); });
    video.autoplay = true; video.playsInline = true; video.controls = false; video.disablePictureInPicture = true;
    video.setAttribute('autoplay', ''); video.setAttribute('playsinline', ''); video.setAttribute('webkit-playsinline', '');
    video.setAttribute('disablepictureinpicture', ''); video.setAttribute('disableremoteplayback', '');
    video.poster = asset('galaxy-launch-poster.webp');
    loadTimer = setTimeout(vectorMotion, 4000);
    selectSource().then(loadVideo).catch(() => loadVideo('galaxy-launch.mp4'));
  };
  window.addEventListener('galaxy:app-ready', () => { ready = true; release(); });
  window.addEventListener('pageshow', event => { if (event.persisted) start(); });
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') hiddenAt = Date.now();
    else { if (active) resume(); if (hiddenAt && Date.now() - hiddenAt >= 60000) { hiddenAt = 0; if (ready && !document.querySelector('[role="dialog"],form[aria-busy="true"]')) start(); } }
  });
  start();
})();
