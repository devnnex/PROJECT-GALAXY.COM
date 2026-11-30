import { expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
vi.mock('../src/services/supabase', () => ({ supabase: { auth: { getSession: vi.fn() } } }));
import { assistantHistory } from '../src/services/galaxy-assistant';
import { AssistantText } from '../src/components/GalaxyAssistant';

it('bounds conversational context and omits failed or pending responses', () => {
  const messages = Array.from({ length: 30 }, (_, i) => ({ role: i % 2 ? 'assistant' : 'user', content: `${i}:` + 'x'.repeat(2400) }));
  messages.push({ role: 'assistant', content: 'incomplete private debug', failed: true }); messages.push({ role: 'user', content: 'next question' });
  const context = assistantHistory(messages);
  expect(context.length).toBeLessThanOrEqual(12); expect(context.reduce((n, item) => n + item.content.length, 0)).toBeLessThanOrEqual(12000);
  expect(context.at(-1).content).toBe('next question'); expect(context[0].role).toBe('user'); expect(context.some((item) => item.content.includes('private debug'))).toBe(false);
});

it('renders formatting while escaping executable model output', () => {
  const html = renderToStaticMarkup(<AssistantText text={'**Riesgo**\n<img src=x onerror=alert(1)> [abrir](javascript:alert(1))'} />);
  expect(html).toContain('<strong>Riesgo</strong>'); expect(html).toContain('&lt;img'); expect(html).not.toContain('<img'); expect(html).not.toContain('<a ');
});
