import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { ApiError } from '@google/genai';

import { createGeminiService, mapGeminiError } from '../src/services/geminiService.js';

/**
 * Тесты адаптера Gemini: перевод сообщений в формат Gemini, разбор ответа,
 * потоковый ответ, таймаут и ошибки. Вместо Google API — подменный клиент.
 */
function fakeClient({ text = 'Ответ Gemini', chunks, error, hang = false, blocked } = {}) {
  const calls = [];
  const response = blocked
    ? { text: undefined, promptFeedback: { blockReason: blocked } }
    : { text, usageMetadata: { promptTokenCount: 12, candidatesTokenCount: 7 } };
  const waitAbort = (signal) =>
    new Promise((_, reject) => {
      // Как настоящий запрос: держит процесс, пока не придёт отмена.
      const keepAlive = setTimeout(() => {}, 10_000);
      signal.addEventListener('abort', () => {
        clearTimeout(keepAlive);
        reject(new Error('aborted'));
      });
    });

  return {
    calls,
    models: {
      async get() {
        if (error) throw error;
        return {};
      },
      async generateContent(req) {
        calls.push(req);
        if (hang) return waitAbort(req.config.abortSignal);
        if (error) throw error;
        return response;
      },
      async generateContentStream(req) {
        calls.push(req);
        if (error) throw error;
        return (async function* () {
          for (const c of chunks ?? [text]) yield { text: c };
          yield { text: '', usageMetadata: { promptTokenCount: 12, candidatesTokenCount: 7 } };
        })();
      },
    },
  };
}

const service = (client, extra = {}) =>
  createGeminiService({ apiKey: 'test', model: 'gemini-flash-latest', timeoutMs: 1000, maxOutputTokens: 100, client, ...extra });

const messages = [
  { role: 'system', content: 'Ты — помощник.' },
  { role: 'user', content: 'Привет' },
  { role: 'assistant', content: 'Здравствуйте!' },
  {
    role: 'user',
    content: [
      { type: 'text', text: 'Что на фото?' },
      { type: 'image_url', image_url: { url: 'data:image/png;base64,iVBORw0KGgo=' } },
    ],
  },
];

describe('Gemini-адаптер', () => {
  it('без ключа сервер не стартует', () => {
    assert.throws(() => createGeminiService({ apiKey: '', model: 'm' }), /GEMINI_API_KEY/);
  });

  it('system → systemInstruction, assistant → model, картинка → inlineData', async () => {
    const client = fakeClient();
    const result = await service(client).complete(messages);

    const req = client.calls[0];
    assert.equal(req.model, 'gemini-flash-latest');
    assert.equal(req.config.systemInstruction, 'Ты — помощник.');
    assert.deepEqual(req.contents.map((c) => c.role), ['user', 'model', 'user']);
    assert.deepEqual(req.contents[2].parts, [
      { text: 'Что на фото?' },
      { inlineData: { mimeType: 'image/png', data: 'iVBORw0KGgo=' } },
    ]);
    assert.deepEqual(result, { text: 'Ответ Gemini', usage: { inputTokens: 12, outputTokens: 7 } });
  });

  it('потоковый ответ собирается из частей', async () => {
    const parts = [];
    const result = await service(fakeClient({ chunks: ['Flutter ', '— это ', 'фреймворк'] })).stream(messages, {
      onDelta: (d) => parts.push(d),
    });
    assert.deepEqual(parts, ['Flutter ', '— это ', 'фреймворк']);
    assert.equal(result.text, 'Flutter — это фреймворк');
    assert.equal(result.usage.outputTokens, 7);
  });

  it('нет ответа дольше таймаута → AI_TIMEOUT', async () => {
    await assert.rejects(service(fakeClient({ hang: true }), { timeoutMs: 50 }).complete(messages), {
      code: 'AI_TIMEOUT',
      status: 504,
    });
  });

  it('клиент закрыл соединение → CLIENT_CLOSED (не таймаут)', async () => {
    const controller = new AbortController();
    const pending = service(fakeClient({ hang: true })).complete(messages, { signal: controller.signal });
    controller.abort();
    await assert.rejects(pending, { code: 'CLIENT_CLOSED' });
  });

  it('503 «модель перегружена» → один автоматический повтор', async () => {
    const client = fakeClient();
    let failures = 1;
    const original = client.models.generateContent;
    client.models.generateContent = async (req) => {
      if (failures-- > 0) throw new ApiError({ status: 503, message: 'high demand' });
      return original(req);
    };
    const result = await service(client, { retryDelayMs: 10, fallbackModel: 'gemini-lite' }).complete(messages);
    assert.equal(client.calls[0].model, 'gemini-lite'); // повтор — на запасной модели
    assert.equal(result.text, 'Ответ Gemini');
  });

  it('основная модель «зависла» → не ждём весь таймаут, отвечает запасная', async () => {
    const slow = fakeClient({ hang: true });
    const fast = fakeClient({ text: 'Ответ запасной модели' });
    const client = {
      models: {
        get: slow.models.get,
        generateContent: (req) =>
          req.model === 'gemini-lite' ? fast.models.generateContent(req) : slow.models.generateContent(req),
      },
    };
    const started = Date.now();
    const result = await service(client, { timeoutMs: 400, fallbackModel: 'gemini-lite' }).complete(messages);
    assert.equal(result.text, 'Ответ запасной модели');
    assert.ok(Date.now() - started < 400, 'переход до общего таймаута');
  });

  it('503 два раза подряд → AI_UNAVAILABLE', async () => {
    const client = fakeClient({ error: new ApiError({ status: 503, message: 'high demand' }) });
    await assert.rejects(service(client, { retryDelayMs: 10 }).complete(messages), { code: 'AI_UNAVAILABLE' });
  });

  it('фильтр безопасности → AI_BLOCKED с понятным текстом', async () => {
    await assert.rejects(service(fakeClient({ blocked: 'SAFETY' })).complete(messages), {
      code: 'AI_BLOCKED',
      message: /фильтр безопасности/,
    });
  });

  describe('ошибки Gemini API', () => {
    const cases = [
      [400, 'API key not valid. Please pass a valid API key.', 'AI_AUTH_ERROR', 502],
      [403, 'Permission denied', 'AI_AUTH_ERROR', 502],
      [429, 'Resource has been exhausted (e.g. check quota).', 'AI_RATE_LIMIT', 503],
      [400, 'Unsupported MIME type', 'AI_BAD_REQUEST', 400],
      [503, 'The model is overloaded.', 'AI_UNAVAILABLE', 502],
      [504, 'Deadline exceeded', 'AI_TIMEOUT', 504],
    ];
    for (const [status, message, code, httpStatus] of cases) {
      it(`${status} «${message.slice(0, 24)}…» → ${code}`, () => {
        const mapped = mapGeminiError(new ApiError({ status, message }));
        assert.equal(mapped.code, code);
        assert.equal(mapped.status, httpStatus);
        assert.doesNotMatch(mapped.message, /API key not valid|exhausted|overloaded/);
      });
    }

    it('сбой сети (fetch failed) → AI_UNAVAILABLE', () => {
      assert.equal(mapGeminiError(new TypeError('fetch failed')).code, 'AI_UNAVAILABLE');
    });

    it('проверка при старте: неверный ключ → понятная причина', async () => {
      const client = fakeClient({ error: new ApiError({ status: 400, message: 'API key not valid' }) });
      await assert.rejects(service(client).check(), /отклонил ключ/);
    });
  });
});
