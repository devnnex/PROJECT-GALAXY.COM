(() => {
  const standalone = window.matchMedia('(display-mode: standalone)').matches || window.matchMedia('(display-mode: fullscreen)').matches || navigator.standalone === true;
  const launch = document.getElementById('pwa-launch');
  if (!standalone || !launch) { launch?.remove(); return; }
  document.documentElement.classList.add('pwa-launching');
  const video = launch.querySelector('video'), sound = launch.querySelector('button');
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  let ready = false, finished = reducedMotion, closed = false, context = null, chimed = false;
  const release = () => {
    if (!ready || !finished || closed) return;
    closed = true;
    clearTimeout(videoTimeout); clearTimeout(slowTimeout);
    launch.classList.add('is-leaving');
    setTimeout(() => { video.pause(); launch.remove(); document.documentElement.classList.remove('pwa-launching'); }, 350);
    setTimeout(() => context?.close().catch(() => {}), 900);
    window.removeEventListener('galaxy:app-ready', appReady);
  };
  const chime = () => {
    if (chimed || !context || context.state !== 'running') return;
    chimed = true;
    // Two soft bell partials, with a short attack and natural decay.
    for (const [frequency, level] of [[1318.5, .11], [2637, .035]]) {
      const oscillator = context.createOscillator(), gain = context.createGain();
      const at = context.currentTime;
      oscillator.type = 'sine'; oscillator.frequency.value = frequency;
      gain.gain.setValueAtTime(0, at); gain.gain.linearRampToValueAtTime(level, at + .012); gain.gain.exponentialRampToValueAtTime(.0001, at + .7);
      oscillator.connect(gain); gain.connect(context.destination); oscillator.start(at); oscillator.stop(at + .75);
    }
  };
  const enableSound = () => {
    const Audio = window.AudioContext || window.webkitAudioContext;
    if (!Audio) { sound.hidden = true; return; }
    context ||= new Audio();
    context.resume().then(() => { if (context.state === 'running') sound.hidden = true; }).catch(() => {});
  };
  sound.addEventListener('click', enableSound);
  enableSound();
  const appReady = () => { ready = true; release(); };
  window.addEventListener('galaxy:app-ready', appReady);
  const end = () => { finished = true; release(); };
  video.addEventListener('ended', () => { chime(); end(); }, { once: true });
  video.addEventListener('error', end, { once: true });
  const videoTimeout = setTimeout(end, 9500);
  const slowTimeout = setTimeout(() => { const status = launch.querySelector('.pwa-status'); if (status) status.textContent = 'Conectando con tu espacio. Un momento más…'; }, 12000);
  if (!reducedMotion) {
    video.src = new URL('galaxy-launch.mp4', document.currentScript.src).href;
    video.play().catch(end);
  }
})();
