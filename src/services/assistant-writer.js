// Smooth the provider's bursts into fast readable updates, without extra model calls.
export function createAssistantWriter({ onText, signal, isHidden = () => false }) {
  let target = '', visible = '', timer = null, ended = false, stopped = false;
  let resolveFinish, rejectFinish;
  const abortError = () => new DOMException('Aborted', 'AbortError');
  const stop = () => {
    stopped = true; clearTimeout(timer); timer = null;
    signal?.removeEventListener('abort', stop);
    rejectFinish?.(abortError());
  };
  const tick = () => {
    timer = null;
    if (stopped || signal?.aborted) return stop();
    const pending = target.length - visible.length;
    let end = isHidden() ? target.length : Math.min(target.length, visible.length + (pending > 1500 ? 20 : pending > 600 ? 12 : 6));
    // Keep surrogate pairs intact (emoji and other astral characters).
    if (end < target.length && /[\uD800-\uDBFF]/.test(target[end - 1])) end += 1;
    if (end > visible.length) { visible = target.slice(0, end); onText(visible); }
    if (visible.length < target.length) schedule();
    else if (ended) { signal?.removeEventListener('abort', stop); resolveFinish?.(); }
  };
  const schedule = () => { if (!timer && !stopped) timer = setTimeout(tick, 24); };
  signal?.addEventListener('abort', stop, { once: true });
  if (signal?.aborted) stop();
  return {
    append(text) { if (!stopped) { target += text; schedule(); } },
    finish(text) {
      if (stopped || signal?.aborted) return Promise.reject(abortError());
      // A final correction is still revealed progressively, rather than dumped at once.
      if (!text.startsWith(visible)) visible = '';
      target = text; ended = true;
      return new Promise((resolve, reject) => { resolveFinish = resolve; rejectFinish = reject; schedule(); });
    },
    stop,
  };
}
