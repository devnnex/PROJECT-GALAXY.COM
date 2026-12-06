import { expect, it, vi } from 'vitest';
import { activateGalaxyAssistant } from '../scripts/activate-galaxy-assistant.mjs';

it('validates the key and deploys all function sources without logging credentials', async () => {
  const log = vi.fn(), calls = [];
  const fetcher = vi.fn(async (url, options) => { calls.push({ url, ...options }); return new Response('{}', { headers: { 'Content-Type': 'application/json' } }); });
  await activateGalaxyAssistant({ token: 'supabase-private-token', openrouterKey: 'sk-or-v1-private-test-key' }, { fetcher, log });
  expect(calls[0].url).toBe('https://openrouter.ai/api/v1/key');
  expect(calls[1].url).toContain('/database/query'); expect(JSON.parse(calls[1].body).query).toContain('consume_assistant_quota');
  expect(calls[2].url).toContain('/secrets'); expect(JSON.parse(calls[2].body)).toContainEqual({ name: 'OPENROUTER_MODEL', value: 'baidu/ernie-5.5-flash-preview:free' });
  const form = calls[3].body;
  expect(form.getAll('file').map((file) => file.name)).toEqual(['index.ts', 'handler.js', 'protocol.js', 'knowledge.js', 'sections.js', 'knowledge-base.js', 'context.js']);
  expect(JSON.parse(form.get('metadata'))).toMatchObject({ name: 'galaxy-assistant', verify_jwt: false });
  expect(JSON.stringify(log.mock.calls)).not.toMatch(/supabase-private-token|sk-or-v1-private-test-key/);
});

it('does not mutate Supabase when OpenRouter rejects the key', async () => {
  const fetcher = vi.fn(async () => new Response('private debug', { status: 401 }));
  await expect(activateGalaxyAssistant({ token: 'test', openrouterKey: 'sk-or-v1-test' }, { fetcher, log: vi.fn() })).rejects.toThrow('OpenRouter no aceptó');
  expect(fetcher).toHaveBeenCalledTimes(1);
});
