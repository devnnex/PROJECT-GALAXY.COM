import { supabase } from './supabase';
import { CONFIG } from '../config';
import { MAX_HISTORY_LENGTH, MAX_MESSAGE_LENGTH, readSseData } from '../../supabase/functions/galaxy-assistant/protocol.js';

export { MAX_MESSAGE_LENGTH };

export function assistantHistory(messages) {
  const history = []; let size = 0;
  for (const message of [...messages].reverse()) {
    if (!message.content || message.failed || message.pending || !['user', 'assistant'].includes(message.role)) continue;
    const content = message.content.slice(0, MAX_MESSAGE_LENGTH);
    if (history.length >= 12 || size + content.length > MAX_HISTORY_LENGTH) break;
    history.unshift({ role: message.role, content }); size += content.length;
  }
  // Avoid starting a bounded conversation with an orphaned assistant response.
  while (history[0]?.role === 'assistant') history.shift();
  return history;
}

export async function streamAssistant({ messages, section, language, signal, onDelta }) {
  const { data, error } = await supabase.auth.getSession();
  if (signal?.aborted) throw new DOMException('Aborted', 'AbortError');
  if (error || !data.session?.access_token) throw new Error('Inicia sesión nuevamente para consultar a Galaxy IA.');
  const response = await fetch(`${CONFIG.SUPABASE_URL}/functions/v1/galaxy-assistant`, {
    method: 'POST', signal,
    headers: { Authorization: `Bearer ${data.session.access_token}`, apikey: CONFIG.SUPABASE_ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ messages: assistantHistory(messages), section, language, timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone }),
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => null);
    throw new Error(detail?.error || 'No pudimos conectar con Galaxy IA. Intenta nuevamente.');
  }
  let result;
  for await (const data of readSseData(response.body)) {
    if (!data) continue;
    const event = JSON.parse(data);
    if (event.type === 'error') throw new Error(event.error);
    if (event.type === 'delta' && typeof event.text === 'string') onDelta(event.text);
    if (event.type === 'done') result = event;
  }
  if (!result || typeof result.answer !== 'string') throw new Error('La respuesta se interrumpió. Intenta de nuevo.');
  return result;
}
