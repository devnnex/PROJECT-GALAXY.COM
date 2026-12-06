import { assistantSections, assistantSystemPrompt, DEFAULT_ASSISTANT_MODEL } from './knowledge.js';
import { parseAssistantResult, partialAnswer, readSseData, validateAssistantInput } from './protocol.js';
import { assistantActions, loadAssistantContext, navigationRequested } from './context.js';

export function createAssistantHandler({ authenticate, consumeQuota, apiKey, loadContext = (_profile, input, _authorization = '') => loadAssistantContext({ input }), model = DEFAULT_ASSISTANT_MODEL, allowedOrigins = ['https://devnnex.github.io', 'http://localhost:5173', 'http://127.0.0.1:5173'], fetcher = fetch }) {
  return async (request) => {
    const origin = request.headers.get('origin');
    const headers = { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', Vary: 'Origin', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS', ...(origin && allowedOrigins.includes(origin) ? { 'Access-Control-Allow-Origin': origin } : {}) };
    const json = (error, status) => new Response(JSON.stringify({ error }), { status, headers });
    if (origin && !allowedOrigins.includes(origin)) return json('Origen no autorizado.', 403);
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    if (request.method !== 'POST') return json('Método no permitido.', 405);
    let profile;
    try { profile = await authenticate(request.headers.get('authorization') || ''); } catch { return json('Inicia sesión nuevamente para usar Galaxy IA.', 401); }
    if (!profile || profile.status !== 'ACTIVE' || profile.isGuest) return json('Necesitas una cuenta Galaxy activa para usar el asistente.', 403);
    let input;
    try {
      // Bound the body before JSON parsing, including requests without Content-Length.
      if (Number(request.headers.get('content-length')) > 60000) return json('La consulta es demasiado extensa.', 413);
      const reader = request.body?.getReader(); if (!reader) return json('Escribe una consulta.', 400);
      const chunks = []; let length = 0;
      try {
        while (true) { const chunk = await reader.read(); if (chunk.done) break; length += chunk.value.length; if (length > 60000) { await reader.cancel(); return json('La consulta es demasiado extensa.', 413); } chunks.push(chunk.value); }
      } finally { reader.releaseLock(); }
      const bytes = new Uint8Array(length); let offset = 0; for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
      input = validateAssistantInput(JSON.parse(new TextDecoder().decode(bytes)));
    } catch { return json('Revisa la consulta y reduce su extensión si es necesario.', 400); }
    if (!apiKey) return json('Galaxy IA está pendiente de activación. Contacta al administrador.', 503);
    if (model !== 'openrouter/free' && !/^[a-z0-9._/-]+:free$/i.test(model)) return json('El modelo gratuito necesita configuración.', 503);
    let quota;
    try { quota = await consumeQuota(profile.id); } catch { return json('No pudimos comprobar la disponibilidad. Intenta de nuevo.', 503); }
    if (!quota?.allowed) return new Response(JSON.stringify({ error: 'Se alcanzó el límite de consultas. Intenta más tarde.', retryAfter: quota?.retryAfter || 60 }), { status: 429, headers: { ...headers, 'Retry-After': String(quota?.retryAfter || 60) } });
    const sections = assistantSections(profile);
    let context;
    try { context = await loadContext(profile, input, request.headers.get('authorization') || ''); }
    catch { context = await loadAssistantContext({ input }); }
    const ownerIdentity = String(profile.email || '').trim().toLowerCase() === 'elkin56ty@gmail.com';
    context = { ...context, capabilities: { canManageUsers: profile.role === 'ADMIN', canCreateMeetings: ownerIdentity, labsOwnerIdentity: ownerIdentity } };
    const query = input.messages.at(-1).content;
    const simpleNavigation = query.length < 220 && navigationRequested(query, input.messages) && !/explica|calcula|riesgo|lotaje|drawdown|compare|calculate/i.test(query);
    const needsCalculation = /calcul|lotaje|lotes|drawdown|expectativa|porcentaje|apalancamiento|risk.reward|expectancy|position.siz/i.test(query);
    const controller = new AbortController();
    const abort = () => controller.abort(); request.signal.addEventListener('abort', abort, { once: true });
    if (request.signal.aborted) controller.abort();
    const timer = setTimeout(abort, 45000);
    const cleanup = () => { clearTimeout(timer); request.signal.removeEventListener('abort', abort); };
    let upstream;
    try {
      upstream = await fetcher('https://openrouter.ai/api/v1/chat/completions', {
        method: 'POST', redirect: 'error', signal: controller.signal,
        headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json', 'X-Title': 'Project Galaxy IA' },
        body: JSON.stringify({ model, stream: true, temperature: 0.2, max_tokens: simpleNavigation ? 900 : 2200,
          provider: { require_parameters: true, max_price: { prompt: 0, completion: 0, request: 0 } },
          reasoning: { enabled: true, effort: needsCalculation ? 'medium' : 'low', exclude: true },
          response_format: { type: 'json_schema', json_schema: { name: 'galaxy_assistant', strict: true, schema: { type: 'object', properties: { answer: { type: 'string' }, destinations: { type: 'array', items: { type: 'string', enum: sections.map(({ id }) => id) } }, eventIds: { type: 'array', items: { type: 'string' } }, autoNavigate: { type: 'boolean' } }, required: ['answer', 'destinations', 'eventIds', 'autoNavigate'], additionalProperties: false } } },
          messages: [{ role: 'system', content: assistantSystemPrompt(sections, input.section, input.language, context, input.messages) }, ...input.messages],
        }),
      });
      if (!upstream.ok || !upstream.body) {
        await upstream.body?.cancel(); cleanup();
        return json(upstream.status === 429 ? 'Los modelos gratuitos están ocupados. Intenta en unos minutos.' : 'El servicio de IA no está disponible. Intenta de nuevo.', upstream.status === 429 ? 429 : 503);
      }
    } catch { cleanup(); return json('La IA tardó demasiado o no pudo conectarse. Intenta de nuevo.', 504); }
    const encoder = new TextEncoder();
    const body = new ReadableStream({
      async start(stream) {
        const send = (event) => stream.enqueue(encoder.encode(`data: ${JSON.stringify(event)}\n\n`));
        let raw = '', emitted = '', completed = false;
        try {
          send({ type: 'start' });
          for await (const data of readSseData(upstream.body)) {
            if (data === '[DONE]') break;
            if (!data) continue;
            const event = JSON.parse(data);
            if (event.error) throw new Error('PROVIDER_ERROR');
            const choice = event.choices?.[0];
            if (choice?.finish_reason === 'length' || choice?.finish_reason === 'error') throw new Error('INCOMPLETE_RESPONSE');
            if (typeof choice?.delta?.content === 'string') raw += choice.delta.content;
            if (raw.length > 18000) throw new Error('RESPONSE_TOO_LARGE');
            const answer = partialAnswer(raw);
            if (answer.length > emitted.length && answer.startsWith(emitted)) { send({ type: 'delta', text: answer.slice(emitted.length) }); emitted = answer; }
            if (choice?.finish_reason === 'stop') completed = true;
          }
          if (!completed) throw new Error('INCOMPLETE_RESPONSE');
          const result = parseAssistantResult(raw, sections);
          const { actions, autoAction } = assistantActions(result, sections, context, input.messages.at(-1).content, input.messages);
          send({ type: 'done', answer: result.answer, destinations: result.destinations, actions, autoAction });
        } catch { try { send({ type: 'error', error: 'La respuesta se interrumpió. Puedes volver a intentarlo.' }); } catch {} }
        finally { cleanup(); try { stream.close(); } catch {} }
      },
      cancel() { abort(); cleanup(); },
    });
    return new Response(body, { headers: { ...headers, 'Content-Type': 'text/event-stream', 'X-Accel-Buffering': 'no' } });
  };
}
