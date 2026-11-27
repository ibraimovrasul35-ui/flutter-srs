import OpenAI from 'openai';

import { mapOpenAIError } from '../errors.js';

/**
 * Обёртка над OpenAI Chat Completions. Единственное место, где сервер
 * обращается к OpenAI; ключ берётся из .env и никогда не уходит клиенту.
 *
 * Интерфейс (его же реализует фейк в тестах):
 *   complete(messages, { signal })            → { text, usage }
 *   stream(messages, { signal, onDelta })      → { text, usage }
 */
export function createOpenAIService({ apiKey, model, timeoutMs, maxOutputTokens }) {
  if (!apiKey) {
    throw new Error('OPENAI_API_KEY не задан. Скопируйте .env.example в .env и укажите ключ.');
  }
  const client = new OpenAI({ apiKey, timeout: timeoutMs, maxRetries: 2 });

  const baseParams = (messages) => ({
    model,
    messages,
    max_completion_tokens: maxOutputTokens,
  });

  const usageOf = (usage) =>
    usage
      ? { inputTokens: usage.prompt_tokens ?? 0, outputTokens: usage.completion_tokens ?? 0 }
      : { inputTokens: 0, outputTokens: 0 };

  return {
    provider: 'openai',
    model,

    async complete(messages, { signal } = {}) {
      try {
        const response = await client.chat.completions.create(baseParams(messages), { signal });
        const text = response.choices[0]?.message?.content?.trim() ?? '';
        return { text, usage: usageOf(response.usage) };
      } catch (error) {
        throw mapOpenAIError(error);
      }
    },

    async stream(messages, { signal, onDelta } = {}) {
      try {
        const stream = await client.chat.completions.create(
          { ...baseParams(messages), stream: true, stream_options: { include_usage: true } },
          { signal },
        );
        let text = '';
        let usage;
        for await (const chunk of stream) {
          const delta = chunk.choices[0]?.delta?.content;
          if (delta) {
            text += delta;
            onDelta?.(delta);
          }
          if (chunk.usage) usage = chunk.usage;
        }
        return { text: text.trim(), usage: usageOf(usage) };
      } catch (error) {
        throw mapOpenAIError(error);
      }
    },
  };
}
