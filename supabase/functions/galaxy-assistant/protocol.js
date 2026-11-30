export const MAX_MESSAGE_LENGTH = 2400;
export const MAX_HISTORY_LENGTH = 12000;

export function validateAssistantInput(input) {
  if (!input || !Array.isArray(input.messages) || !input.messages.length || input.messages.length > 12) throw new Error('INVALID_INPUT');
  let total = 0;
  const messages = input.messages.map((message) => {
    if (!message || !['user', 'assistant'].includes(message.role) || typeof message.content !== 'string' || !message.content.trim() || message.content.length > MAX_MESSAGE_LENGTH) throw new Error('INVALID_INPUT');
    total += message.content.length;
    return { role: message.role, content: message.content.trim() };
  });
  if (total > MAX_HISTORY_LENGTH || messages.at(-1).role !== 'user') throw new Error('INVALID_INPUT');
  return { messages, section: typeof input.section === 'string' ? input.section.slice(0, 50) : '', language: input.language === 'en' ? 'en' : 'es', timeZone: typeof input.timeZone === 'string' ? input.timeZone.slice(0, 80) : 'America/Bogota' };
}

// Extract only completed JSON string characters while a structured answer streams in.
// Partial escapes (including Unicode) wait for the next provider chunk.
export function partialAnswer(raw) {
  const match = /"answer"\s*:\s*"/.exec(raw);
  if (!match) return '';
  const start = match.index + match[0].length;
  let end = start;
  for (let i = start; i < raw.length; i += 1) {
    if (raw[i] === '"') break;
    if (raw[i] === '\\') {
      const length = raw[i + 1] === 'u' ? 6 : 2;
      if (i + length > raw.length) break;
      i += length - 1;
    }
    end = i + 1;
  }
  try { return JSON.parse(`"${raw.slice(start, end)}"`); } catch { return ''; }
}

export function parseAssistantResult(raw, sections) {
  const parsed = JSON.parse(raw.trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, ''));
  if (typeof parsed.answer !== 'string' || !parsed.answer.trim() || parsed.answer.length > 10000) throw new Error('INVALID_RESPONSE');
  const allowed = new Set(sections.map(({ id }) => id));
  return { answer: parsed.answer.trim(), destinations: [...new Set(Array.isArray(parsed.destinations) ? parsed.destinations : [])].filter((id) => allowed.has(id)).slice(0, 3), eventIds: Array.isArray(parsed.eventIds) ? parsed.eventIds.filter((id) => typeof id === 'string').slice(0, 3) : [], autoNavigate: parsed.autoNavigate === true };
}

export async function* readSseData(body) {
  if (!body) throw new Error('EMPTY_STREAM');
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  try {
    while (true) {
      const { value, done } = await reader.read();
      buffer += decoder.decode(value, { stream: !done });
      let lineEnd;
      while ((lineEnd = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, lineEnd).replace(/\r$/, ''); buffer = buffer.slice(lineEnd + 1);
        if (line.startsWith('data:')) yield line.slice(5).trim();
      }
      if (buffer.length > 100000) throw new Error('STREAM_TOO_LARGE');
      if (done) { if (buffer.startsWith('data:')) yield buffer.slice(5).trim(); break; }
    }
  } finally { await reader.cancel().catch(() => {}); reader.releaseLock(); }
}
