import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';
import { DEFAULT_ASSISTANT_MODEL } from '../supabase/functions/galaxy-assistant/knowledge.js';

export async function activateGalaxyAssistant({ token, openrouterKey, projectRef = 'xdsqtuubsptpzwadecha' }, { fetcher = fetch, log = console.log } = {}) {
  if (!token?.trim() || !/^sk-or-v1-[a-zA-Z0-9_-]+$/.test(openrouterKey || '') || !/^[a-z0-9]{20}$/.test(projectRef)) throw new Error('Revisa el Access Token de Supabase y la API key de OpenRouter.');
  const call = async (path, body, multipart = false) => {
    const response = await fetcher(`https://api.supabase.com/v1/projects/${projectRef}${path}`, {
      method: 'POST', redirect: 'error', headers: { Authorization: `Bearer ${token.trim()}`, ...(multipart ? {} : { 'Content-Type': 'application/json' }) },
      body: multipart ? body : JSON.stringify(body), signal: AbortSignal.timeout(120000),
    });
    if (!response.ok) throw new Error(`Supabase no completó ${path.split('?')[0]} (HTTP ${response.status}). Revisa los permisos y vuelve a ejecutar.`);
    return response.status === 204 ? null : response.json();
  };
  log('1/4 Validando la clave de OpenRouter sin generar consultas...');
  const check = await fetcher('https://openrouter.ai/api/v1/key', { redirect: 'error', headers: { Authorization: `Bearer ${openrouterKey}` }, signal: AbortSignal.timeout(15000) });
  if (!check.ok) throw new Error('OpenRouter no aceptó la clave. No se modificó la configuración.');
  await check.body?.cancel();
  log('2/4 Aplicando contadores privados y permisos...');
  const migration = await readFile(new URL('../supabase/migrations/20261129090000_galaxy_assistant.sql', import.meta.url), 'utf8');
  await call('/database/query', { query: `begin;\n${migration}\ncommit;` });
  log('3/4 Guardando la clave únicamente en Supabase...');
  await call('/secrets', [{ name: 'OPENROUTER_API_KEY', value: openrouterKey }, { name: 'OPENROUTER_MODEL', value: DEFAULT_ASSISTANT_MODEL }, { name: 'ASSISTANT_GLOBAL_DAILY_LIMIT', value: '45' }]);
  log('4/4 Desplegando Galaxy IA con respuestas en streaming...');
  const form = new FormData();
  form.set('metadata', JSON.stringify({ name: 'galaxy-assistant', entrypoint_path: 'index.ts', verify_jwt: false }));
  for (const name of ['index.ts', 'handler.js', 'protocol.js', 'knowledge.js', 'sections.js', 'knowledge-base.js', 'context.js']) {
    form.append('file', new Blob([await readFile(new URL(`../supabase/functions/galaxy-assistant/${name}`, import.meta.url), 'utf8')], { type: 'application/typescript' }), name);
  }
  await call('/functions/deploy?slug=galaxy-assistant', form, true);
  log('Galaxy IA desplegado. Publica la compilación del sitio y prueba una consulta desde una cuenta activa.');
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  try { let input = ''; for await (const chunk of process.stdin) input += chunk; await activateGalaxyAssistant(JSON.parse(input)); }
  catch (error) { console.error(error?.message?.startsWith('Supabase no completó') || error?.message?.startsWith('OpenRouter no aceptó') || error?.message?.startsWith('Revisa el Access Token') ? error.message : 'No se pudo activar Galaxy IA. Comprueba la conexión y las credenciales; no se muestran claves.'); process.exitCode = 1; }
}
