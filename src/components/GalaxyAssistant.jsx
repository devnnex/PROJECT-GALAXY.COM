import { useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { ArrowDown, ArrowUp, ArrowUpRight, BookOpen, Check, Copy, Maximize2, Minimize2, Orbit, RotateCcw, Sparkles, Square, Trash2, X } from 'lucide-react';
import { assistantSections } from '../../supabase/functions/galaxy-assistant/sections.js';
import { MAX_MESSAGE_LENGTH, streamAssistant } from '../services/galaxy-assistant';
import { createAssistantWriter } from '../services/assistant-writer';
import '../galaxy-assistant.css';

const welcome = (english) => ({ id: 'welcome', role: 'assistant', content: english ? 'Hi, I’m Galaxy IA. I can help you explore the platform, understand XAUUSD and build a trading plan with sound risk management.\n\nWhat would you like to work on?' : 'Hola, soy Galaxy IA. Te ayudo a explorar la plataforma, entender XAUUSD y preparar tu operativa con una gestión de riesgo consciente.\n\n¿Qué te gustaría resolver hoy?', destinations: [] });

// React escapes every fragment; model output never becomes HTML or an external link.
export function AssistantText({ text }) {
  return <div className="gai-copy">{String(text).split(/(\*\*[^*]+\*\*)/g).map((part, index) => part.startsWith('**') && part.endsWith('**') ? <strong key={index}>{part.slice(2, -2)}</strong> : <span key={index}>{part}</span>)}</div>;
}

export default function GalaxyAssistant({ user, section, navigate, onAction, availableIds, meetingActive = false }) {
  const english = user.language === 'en';
  const [open, setOpen] = useState(false), [expanded, setExpanded] = useState(false);
  const [messages, setMessages] = useState(() => [welcome(english)]);
  const [draft, setDraft] = useState(''), [busy, setBusy] = useState(false), [failure, setFailure] = useState(null);
  const [copied, setCopied] = useState(''), [atBottom, setAtBottom] = useState(true);
  const input = useRef(null), launcher = useRef(null), log = useRef(null), panel = useRef(null), request = useRef(null), follow = useRef(true), copyTimer = useRef(null), wasOpen = useRef(false);
  const currentSection = useRef(section);
  useEffect(() => { currentSection.current = section; }, [section]);
  const sections = useMemo(() => assistantSections(user).filter(({ id }) => availableIds.includes(id)), [user.role, user.isGuest, availableIds.join(',')]);
  const current = sections.find(({ id }) => id === section);
  const label = (item) => english ? item.english : item.label;
  const prompts = english ? [current ? `How do I use ${current.english}?` : 'Help me find a feature', 'Explain XAUUSD position sizing with a simple example', 'Help me prepare my trading session'] : [current ? `¿Cómo uso ${current.label}?` : 'Ayúdame a encontrar una función', 'Explícame el lotaje de XAUUSD con un ejemplo fácil', 'Ayúdame a preparar mi sesión de trading'];
  const close = () => { setOpen(false); launcher.current?.focus(); };
  const performAction = (action) => {
    if (!action || !sections.some(({ id }) => id === action.section)) return;
    if (onAction) onAction(action); else navigate(action.section);
    close();
  };
  const scrollBottom = () => { follow.current = true; setAtBottom(true); log.current?.scrollTo({ top: log.current.scrollHeight, behavior: 'smooth' }); };

  useEffect(() => () => { request.current?.abort(); clearTimeout(copyTimer.current); }, []);
  useEffect(() => {
    if (!open) { if (wasOpen.current) launcher.current?.focus(); return; }
    wasOpen.current = true;
    const frame = requestAnimationFrame(() => { input.current?.focus(); if (log.current) log.current.scrollTop = messages.length === 1 ? 0 : log.current.scrollHeight; });
    const viewport = window.visualViewport;
    const resize = () => {
      const height = viewport?.height || window.innerHeight;
      panel.current?.style.setProperty('--gai-viewport-height', `${height}px`);
      panel.current?.style.setProperty('--gai-keyboard-offset', `${Math.max(0, window.innerHeight - height - (viewport?.offsetTop || 0))}px`);
    };
    resize(); viewport?.addEventListener('resize', resize); viewport?.addEventListener('scroll', resize); window.addEventListener('resize', resize);
    return () => { cancelAnimationFrame(frame); viewport?.removeEventListener('resize', resize); viewport?.removeEventListener('scroll', resize); window.removeEventListener('resize', resize); };
  }, [open]);
  useEffect(() => { if (open && follow.current && log.current) log.current.scrollTop = messages.length === 1 ? 0 : log.current.scrollHeight; }, [messages, busy, open]);
  useEffect(() => {
    const receive = () => setOpen(true);
    window.addEventListener('galaxy:open-assistant', receive);
    return () => window.removeEventListener('galaxy:open-assistant', receive);
  }, []);

  const stop = () => { request.current?.abort(); };
  const send = async (text = draft, retry = false) => {
    const content = text.trim();
    if (!content || content.length > MAX_MESSAGE_LENGTH || request.current) return;
    const controller = new AbortController(); request.current = controller;
    const id = `ai-${Date.now()}`;
    const history = retry ? messages.filter((message) => !message.failed && !message.pending) : [...messages, { id: `user-${Date.now()}`, role: 'user', content }];
    // The greeting is UI copy; every user query below goes through the model.
    const context = history.filter((message) => message.id !== 'welcome');
    setMessages([...history, { id, role: 'assistant', content: '', destinations: [], pending: true }]);
    setDraft(''); setFailure(null); setBusy(true); follow.current = true; setAtBottom(true);
    const timeout = setTimeout(() => controller.abort('timeout'), 55000);
    const writer = createAssistantWriter({ signal: controller.signal, isHidden: () => document.hidden,
      onText: (text) => setMessages((items) => items.map((message) => message.id === id ? { ...message, content: text } : message)),
    });
    try {
      const result = await streamAssistant({ messages: context, section, language: english ? 'en' : 'es', signal: controller.signal,
        onDelta: writer.append,
      });
      clearTimeout(timeout);
      await writer.finish(result.answer);
      if (controller.signal.aborted) throw new DOMException('Aborted', 'AbortError');
      const actions = Array.isArray(result.actions) ? result.actions.filter((action) => ['navigate', 'calendar_event'].includes(action.type) && sections.some(({ id }) => id === action.section)) : (result.destinations || []).filter((destination) => sections.some(({ id }) => id === destination)).map((section) => ({ type: 'navigate', section, label: label(sections.find((item) => item.id === section)) }));
      setMessages((items) => items.map((message) => message.id === id ? { ...message, content: result.answer, actions, pending: false } : message));
      const autoAction = result.autoAction && actions.find((action) => action.type === result.autoAction.type && action.section === result.autoAction.section && action.eventId === result.autoAction.eventId);
      if (autoAction && currentSection.current === section) performAction(autoAction);
    } catch (error) {
      const stopped = controller.signal.aborted && controller.signal.reason !== 'timeout';
      setMessages((items) => items.map((message) => message.id === id ? { ...message, pending: false, failed: true, stopped } : message));
      setFailure({ content, message: stopped ? (english ? 'Response stopped.' : 'Respuesta detenida.') : controller.signal.aborted ? (english ? 'The response took too long. Try again.' : 'La respuesta tardó demasiado. Intenta de nuevo.') : error.message });
    } finally { clearTimeout(timeout); writer.stop(); if (request.current === controller) { request.current = null; setBusy(false); } }
  };
  const reset = () => { if (busy) return; follow.current = true; setAtBottom(true); setMessages([welcome(english)]); setFailure(null); setDraft(''); input.current?.focus(); };
  const copy = async (message) => { try { await navigator.clipboard.writeText(message.content); setCopied(message.id); clearTimeout(copyTimer.current); copyTimer.current = setTimeout(() => setCopied(''), 1800); } catch { setCopied(''); } };

  return createPortal(<div className={`gai-root ${meetingActive ? 'gai-with-meeting' : ''}`}>
    {!open && <button ref={launcher} type="button" className="gai-launcher" onClick={() => setOpen(true)} aria-haspopup="dialog" aria-expanded={false} aria-controls="galaxy-ai-panel"><span className="gai-launcher-orbit"><Sparkles size={21} /></span><span><strong>Galaxy IA</strong><small>{english ? 'Your trading copilot' : 'Tu copiloto de trading'}</small></span><span className="gai-status-dot" /></button>}
    {open && <section id="galaxy-ai-panel" ref={panel} className={`gai-panel ${expanded ? 'gai-expanded' : ''}`} role="dialog" aria-modal="false" aria-labelledby="galaxy-ai-title" onKeyDown={(event) => { if (event.key === 'Escape') { event.stopPropagation(); close(); } if (event.key === 'Tab') { const focusables = [...panel.current.querySelectorAll('button:not(:disabled),textarea')].filter((element) => element.getClientRects().length); const first = focusables[0], last = focusables.at(-1); if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); } else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); } } }}>
      <header className="gai-header"><span className="gai-avatar"><Orbit size={24} /></span><div><h2 id="galaxy-ai-title">Galaxy <em>IA</em></h2><p><span className="gai-status-dot" />{busy ? (english ? 'Writing a response…' : 'Escribiendo una respuesta…') : (english ? 'Platform & trading assistant' : 'Asistente de plataforma y trading')}</p></div><div className="gai-header-actions"><button type="button" className="gai-icon" onClick={reset} disabled={busy || messages.length === 1} title={english ? 'New conversation' : 'Nueva conversación'} aria-label={english ? 'New conversation' : 'Nueva conversación'}><Trash2 size={16} /></button><button type="button" className="gai-icon gai-expand" onClick={() => setExpanded(!expanded)} aria-label={english ? 'Resize chat' : 'Cambiar tamaño del chat'}>{expanded ? <Minimize2 size={17} /> : <Maximize2 size={17} />}</button><button type="button" className="gai-icon" onClick={close} aria-label={english ? 'Close assistant' : 'Cerrar asistente'}><X size={20} /></button></div></header>
      <div className="gai-context"><span><span className="gai-context-dot" />{current ? label(current) : 'PROJECT GALAXY'}</span><span><Sparkles size={12} />{english ? 'AI in every response' : 'IA en cada respuesta'}</span></div>
      <div className="gai-log" ref={log} role="log" aria-label={english ? 'Conversation with Galaxy IA' : 'Conversación con Galaxy IA'} aria-live="off" onScroll={() => { const element = log.current; follow.current = element.scrollHeight - element.scrollTop - element.clientHeight < 65; setAtBottom(follow.current); }}>
        {messages.length === 1 && <div className="gai-intro"><div className="gai-intro-symbol"><Orbit size={31} /><Sparkles size={13} /></div><p>GALAXY INTELLIGENCE</p><h3>{english ? <>A clearer path.<br /><span>A better decision.</span></> : <>Más claridad.<br /><span>Mejores decisiones.</span></>}</h3></div>}
        {messages.map((message) => <article key={message.id} className={`gai-message gai-${message.role} ${message.pending ? 'gai-streaming' : ''}`}><div className="gai-message-label">{message.role === 'assistant' ? <><Sparkles size={12} /> Galaxy IA</> : english ? 'You' : 'Tú'}{message.id !== 'welcome' && message.role === 'assistant' && !message.pending && message.content && <button type="button" className="gai-copy-button" onClick={() => copy(message)} aria-label={english ? 'Copy response' : 'Copiar respuesta'}>{copied === message.id ? <Check size={13} /> : <Copy size={13} />}</button>}</div>
          {message.content && <AssistantText text={message.content} />}
          {message.pending && <span className="gai-typing" role="status"><i /><i /><i /><span>{english ? 'Galaxy IA is writing' : 'Galaxy IA está escribiendo'}</span></span>}
          {message.failed && message.content && <small className="gai-incomplete">{english ? 'Incomplete response' : 'Respuesta incompleta'}</small>}
          {message.actions?.length > 0 && <div className="gai-destinations">{message.actions.map((action) => <button type="button" key={`${action.section}-${action.eventId || ''}`} onClick={() => performAction(action)}>{action.type === 'navigate' ? label(sections.find(({ id }) => id === action.section)) : action.label}<ArrowUpRight size={14} /></button>)}</div>}
        </article>)}
        {messages.length === 1 && <div className="gai-suggestions">{prompts.map((prompt, index) => <button type="button" key={prompt} onClick={() => send(prompt)}>{index === 1 ? <BookOpen size={16} /> : <Sparkles size={16} />}<span>{prompt}</span><ArrowUpRight size={14} /></button>)}</div>}
        {failure && <div className="gai-error" role="alert"><p>{failure.message}</p><button type="button" disabled={busy} onClick={() => send(failure.content, true)}><RotateCcw size={13} />{english ? 'Try again' : 'Reintentar'}</button></div>}
      </div>
      {!atBottom && <button type="button" className="gai-scroll" onClick={scrollBottom} aria-label={english ? 'Scroll to latest response' : 'Ver última respuesta'}><ArrowDown size={15} /></button>}
      <div className="gai-announcement" role="status" aria-live="polite">{busy ? (english ? 'Galaxy IA is writing a response.' : 'Galaxy IA está escribiendo una respuesta.') : messages.length > 1 && !failure ? (english ? 'Response ready.' : 'Respuesta lista.') : ''}</div>
      <form className="gai-composer" onSubmit={(event) => { event.preventDefault(); send(); }}><label htmlFor="galaxy-ai-input" className="gai-announcement">{english ? 'Your question' : 'Tu consulta'}</label><textarea ref={input} id="galaxy-ai-input" rows={2} value={draft} maxLength={MAX_MESSAGE_LENGTH} onChange={(event) => setDraft(event.target.value)} placeholder={english ? 'Ask about Galaxy or trading…' : 'Pregunta sobre Galaxy o trading…'} onKeyDown={(event) => { if (event.key === 'Enter' && !event.shiftKey && !event.nativeEvent.isComposing) { event.preventDefault(); send(); } }} /><div className="gai-composer-bottom"><span>{draft.length > 2000 ? `${draft.length}/${MAX_MESSAGE_LENGTH}` : english ? 'Enter to send · Shift + Enter for a new line' : 'Enter para enviar · Shift + Enter para otra línea'}</span>{busy ? <button type="button" className="gai-send gai-stop" onClick={stop} aria-label={english ? 'Stop response' : 'Detener respuesta'}><Square size={13} fill="currentColor" /></button> : <button type="submit" className="gai-send" disabled={!draft.trim()} aria-label={english ? 'Send question' : 'Enviar consulta'}><ArrowUp size={18} /></button>}</div></form>
      <footer className="gai-footer">{english ? 'AI can make mistakes. Trading education; no live prices.' : 'La IA puede cometer errores. Educación de trading; sin precios en vivo.'}</footer>
    </section>}
  </div>, document.body);
}
