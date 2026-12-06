(() => {
  const standalone = window.matchMedia('(display-mode: standalone)').matches || window.matchMedia('(display-mode: fullscreen)').matches || navigator.standalone === true;
  const launch = document.getElementById('pwa-launch');
  if (!standalone || !launch) { launch?.remove(); return; }
  const template = launch.cloneNode(true), base = new URL('.', document.currentScript.src);
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  let ready = Boolean(window.__GALAXY_APP_READY__), active = false, hiddenAt = 0, release = () => {};
  const start = () => {
    if (active || window.__GALAXY_MEETING_ACTIVE__) return;
    const overlay = document.getElementById('pwa-launch') || template.cloneNode(true);
    if (!overlay.isConnected) document.body.appendChild(overlay);
    active = true;
    document.documentElement.classList.add('pwa-launching');
    const video = overlay.querySelector('video'), sound = overlay.querySelector('.pwa-sound');
    const play = overlay.querySelector('.pwa-replay'), skip = overlay.querySelector('.pwa-skip'), status = overlay.querySelector('.pwa-status');
    let finished = false, closing = false, context = null, chimed = false, loadTimer;
    const previousFocus = document.activeElement;
    const slowTimer = setTimeout(() => { if (finished && !ready) status.textContent = 'Conectando con tu espacio. Un momento más…'; }, 15000);
    release = () => {
      // Backend readiness never completes the presentation. Only ended or an explicit skip can.
      if (!ready || !finished || closing) return;
      closing = true;
      clearTimeout(loadTimer); clearTimeout(slowTimer);
      overlay.classList.add('is-leaving');
      setTimeout(() => { video.pause(); overlay.remove(); document.documentElement.classList.remove('pwa-launching'); active = false; if (previousFocus?.isConnected) previousFocus.focus({ preventScroll: true }); }, 350);
      const audio = context; setTimeout(() => audio?.close().catch(() => {}), 900);
    };
    const chime = () => {
      if (chimed || !context || context.state !== 'running') return;
      chimed = true;
      for (const [frequency, level] of [[1318.5, .11], [2637, .035]]) {
        const oscillator = context.createOscillator(), gain = context.createGain(), at = context.currentTime;
        oscillator.type = 'sine'; oscillator.frequency.value = frequency;
        gain.gain.setValueAtTime(0, at); gain.gain.linearRampToValueAtTime(level, at + .012); gain.gain.exponentialRampToValueAtTime(.0001, at + .7);
        oscillator.connect(gain); gain.connect(context.destination); oscillator.start(at); oscillator.stop(at + .75);
      }
    };
    const enableSound = () => {
      try {
        const Audio = window.AudioContext || window.webkitAudioContext;
        if (!Audio) { sound.hidden = true; return; }
        context ||= new Audio();
        context.resume().then(() => { if (context.state === 'running') sound.hidden = true; }).catch(() => {});
      } catch { sound.hidden = true; }
    };
    const recovery = (message) => {
      if (finished || closing) return;
      status.textContent = message; play.hidden = false; skip.hidden = false;
    };
    const watchLoad = () => { clearTimeout(loadTimer); loadTimer = setTimeout(() => recovery('El video tarda en cargar. Puedes reintentar o continuar.'), 20000); };
    const attemptPlay = () => {
      play.hidden = true; status.textContent = 'Bienvenido a tu universo Galaxy';
      if (video.error) video.load();
      watchLoad();
      try { const attempt = video.play(); attempt?.catch(() => { clearTimeout(loadTimer); recovery('Toca Reproducir para ver la presentación.'); }); }
      catch { recovery('Toca Reproducir para ver la presentación.'); }
    };
    sound.addEventListener('click', enableSound); enableSound();
    play.addEventListener('click', () => { enableSound(); attemptPlay(); });
    skip.addEventListener('click', () => { video.pause(); finished = true; status.textContent = 'Preparando tu espacio'; release(); });
    skip.hidden = !reducedMotion;
    video.addEventListener('playing', () => { clearTimeout(loadTimer); play.hidden = true; skip.hidden = !reducedMotion; status.textContent = 'Bienvenido a tu universo Galaxy'; });
    video.addEventListener('waiting', watchLoad);
    video.addEventListener('ended', () => { clearTimeout(loadTimer); chime(); finished = true; status.textContent = 'Preparando tu espacio'; release(); }, { once: true });
    video.addEventListener('error', () => { clearTimeout(loadTimer); recovery('No pudimos cargar la presentación. Puedes reintentar o continuar.'); });
    // Set both properties and attributes before loading for Safari's inline autoplay policy.
    video.muted = true; video.defaultMuted = true; video.playsInline = true;
    video.setAttribute('muted', ''); video.setAttribute('playsinline', ''); video.setAttribute('webkit-playsinline', '');
    video.poster = new URL('galaxy-launch-poster.webp', base).href;
    video.src = new URL('galaxy-launch.mp4', base).href;
    video.load(); attemptPlay();
  };
  window.addEventListener('galaxy:app-ready', () => { ready = true; release(); });
  window.addEventListener('pageshow', event => { if (event.persisted) start(); });
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') hiddenAt = Date.now();
    else if (hiddenAt && Date.now() - hiddenAt >= 60000) {
      hiddenAt = 0;
      if (ready && !document.querySelector('[role="dialog"],form[aria-busy="true"]')) start();
    }
  });
  start();
})();
