import { afterEach, expect, it, vi } from 'vitest';
import { createAssistantWriter } from '../src/services/assistant-writer.js';
afterEach(() => vi.useRealTimers());

it('reveals a single provider burst progressively and finishes without a final text jump', async () => {
  vi.useFakeTimers(); const onText = vi.fn(); const writer = createAssistantWriter({ onText });
  const answer = 'Claro, te llevo a la reunión de mañana. '.repeat(8);
  writer.append(answer);
  const done = writer.finish(answer);
  expect(onText).not.toHaveBeenCalled();
  await vi.advanceTimersByTimeAsync(24);
  expect(onText.mock.calls[0][0].length).toBeGreaterThan(0); expect(onText.mock.calls[0][0].length).toBeLessThan(answer.length);
  await vi.runAllTimersAsync(); await done;
  expect(onText.mock.calls.length).toBeGreaterThan(10); expect(onText.mock.lastCall[0]).toBe(answer);
  for (let i = 1; i < onText.mock.calls.length; i++) expect(onText.mock.calls[i][0].startsWith(onText.mock.calls[i - 1][0])).toBe(true);
});

it('keeps streaming updates in order and never splits an emoji surrogate pair', async () => {
  vi.useFakeTimers(); const onText = vi.fn(), writer = createAssistantWriter({ onText });
  writer.append('12345🚀'); await vi.advanceTimersByTimeAsync(48); writer.append(' ¡Vamos!');
  const done = writer.finish('12345🚀 ¡Vamos!'); await vi.runAllTimersAsync(); await done;
  expect(onText.mock.calls.some(([text]) => /[\uD800-\uDBFF]$/.test(text))).toBe(false);
  expect(onText.mock.lastCall[0]).toBe('12345🚀 ¡Vamos!');
});

it('stops immediately during presentation as well as generation', async () => {
  vi.useFakeTimers(); const onText = vi.fn(), controller = new AbortController();
  const writer = createAssistantWriter({ onText, signal: controller.signal }); writer.append('x'.repeat(200));
  const done = writer.finish('x'.repeat(200)); const rejected = expect(done).rejects.toMatchObject({ name: 'AbortError' });
  await vi.advanceTimersByTimeAsync(48); const count = onText.mock.calls.length; controller.abort();
  await rejected; await vi.runAllTimersAsync(); expect(onText).toHaveBeenCalledTimes(count);
});

it('does not leave a long animation backlog in hidden tabs', async () => {
  vi.useFakeTimers(); const onText = vi.fn(), writer = createAssistantWriter({ onText, isHidden: () => true });
  const done = writer.finish('x'.repeat(5000)); await vi.advanceTimersByTimeAsync(24); await done;
  expect(onText).toHaveBeenCalledTimes(1); expect(onText.mock.lastCall[0]).toHaveLength(5000);
});
