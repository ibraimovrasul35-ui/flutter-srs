import { ApiError, GoogleGenAI } from '@google/genai';

import { AppError } from '../errors.js';

/**
 * Обёртка над Google Gemini API (пакет @google/genai). Тот же интерфейс,
 * что у openaiService, поэтому остальной сервер не знает, какой AI работает:
 *   complete(messages, { signal })            → { text, usage }
 *   stream(messages, { signal, onDelta })      → { text, usage }
 *
 * На вход приходят сообщения в общем формате чата
 * ({ role: 'system' | 'user' | 'assistant', content }). Здесь они
 * переводятся в формат Gemini: system → systemInstruction,
 * assistant → role 'model', картинка → inlineData.
 */
export function createGeminiService({
  apiKey,
  model,
  timeoutMs,
  maxOutputTokens,
  fallbackModel,
  apiVersion = 'v1beta',
  retryDelayMs = 1000,
  logger,
  client: injected,
}) {
  if (!apiKey) {
    throw new Error('GEMINI_API_KEY не задан. Скопируйте .env.example в .env и укажите ключ.');
  }
  // v1beta: в версии v1 новые модели Gemini недоступны (запрос зависает или 404).
  // [injected] — подменный клиент для автотестов.
  const client = injected ?? new GoogleGenAI({ apiKey, httpOptions: { apiVersion } });

  /**
   * У Gemini бывают всплески нагрузки: 503 «модель перегружена» или ответ
   * дольше минуты. Тогда делаем один повтор — на запасной модели
   * [fallbackModel] (если задана) или на той же. Пользователь его не замечает.
   *
   * [slowAfterMs] — если первая попытка не ответила за это время, не ждём
   * весь таймаут, а сразу переспрашиваем запасную модель. Только для
   * обычного ответа: начатый потоковый ответ обрывать нельзя.
   */
  async function withRetry(call, signal, { slowAfterMs } = {}) {
    const attempt = slowAfterMs ? AbortSignal.any([signal, AbortSignal.timeout(slowAfterMs)]) : signal;
    try {
      return await call(model, attempt);
    } catch (error) {
      if (signal.aborted) throw error;
      const overloaded = error instanceof ApiError && error.status === 503;
      const slow = attempt.aborted;
      if (!overloaded && !slow) throw error;
      const retryModel = fallbackModel || model;
      logger?.warn('ai_retry', { reason: slow ? 'slow' : 'overloaded', model, retryModel });
      if (overloaded) await new Promise((resolve) => setTimeout(resolve, retryDelayMs));
      if (signal.aborted) throw error;
      return call(retryModel, signal);
    }
  }

  function toGemini(messages) {
    const system = messages.filter((m) => m.role === 'system').map((m) => m.content).join('\n\n');
    const contents = messages
      .filter((m) => m.role !== 'system')
      .map((m) => ({
        role: m.role === 'assistant' ? 'model' : 'user',
        parts: toParts(m.content),
      }));
    return { system, contents };
  }

  function toParts(content) {
    if (typeof content === 'string') return [{ text: content }];
    return content.map((part) => {
      if (part.type === 'text') return { text: part.text };
      // data:image/jpeg;base64,XXXX → inlineData
      const [, mimeType, data] = part.image_url.url.match(/^data:([^;]+);base64,(.*)$/s);
      return { inlineData: { mimeType, data } };
    });
  }

  function request(messages, signal, modelName = model) {
    const { system, contents } = toGemini(messages);
    return {
      model: modelName,
      contents,
      config: {
        systemInstruction: system || undefined,
        maxOutputTokens,
        abortSignal: signal,
      },
    };
  }

  const usageOf = (meta) => ({
    inputTokens: meta?.promptTokenCount ?? 0,
    outputTokens: (meta?.candidatesTokenCount ?? 0) + (meta?.thoughtsTokenCount ?? 0),
  });

  /** Сигнал отмены: закрытие соединения клиентом ИЛИ наш таймаут. */
  function withTimeout(clientSignal, ms) {
    const timeout = AbortSignal.timeout(ms);
    const signals = clientSignal ? [clientSignal, timeout] : [timeout];
    return { signal: AbortSignal.any(signals), timeout, clientSignal };
  }

  function fail(error, { timeout, clientSignal }) {
    if (clientSignal?.aborted) {
      return new AppError(499, 'CLIENT_CLOSED', 'Запрос отменён клиентом', { cause: error });
    }
    if (timeout.aborted) {
      return new AppError(504, 'AI_TIMEOUT', 'AI слишком долго отвечает. Попробуйте ещё раз', { cause: error });
    }
    return mapGeminiError(error);
  }

  /** Пустой ответ: чаще всего сработал фильтр безопасности Gemini. */
  function checkBlocked(response) {
    const reason = response?.promptFeedback?.blockReason;
    const finish = response?.candidates?.[0]?.finishReason;
    if (reason || ['SAFETY', 'PROHIBITED_CONTENT', 'BLOCKLIST', 'SPII', 'IMAGE_SAFETY'].includes(finish)) {
      throw new AppError(400, 'AI_BLOCKED', 'AI отказался отвечать на этот запрос (фильтр безопасности). Переформулируйте вопрос', {
        details: undefined,
        cause: new Error(`blocked: ${reason ?? finish}`),
      });
    }
  }

  return {
    model,
    provider: 'gemini',

    /** Проверка при старте: ключ рабочий и модель существует. */
    async check() {
      try {
        await client.models.get({ model });
      } catch (error) {
        const mapped = mapGeminiError(error);
        throw new Error(
          mapped.code === 'AI_AUTH_ERROR'
            ? 'Gemini отклонил ключ: проверьте GEMINI_API_KEY'
            : `Модель Gemini "${model}" недоступна: ${error.message}. Укажите другую в GEMINI_MODEL`,
        );
      }
    },

    async complete(messages, { signal } = {}) {
      const ctx = withTimeout(signal, timeoutMs);
      try {
        const response = await withRetry(
          (m, sig) => client.models.generateContent(request(messages, sig, m)),
          ctx.signal,
          { slowAfterMs: Math.min(25_000, Math.floor(timeoutMs / 2)) },
        );
        const text = response.text?.trim() ?? '';
        if (!text) checkBlocked(response);
        return { text, usage: usageOf(response.usageMetadata) };
      } catch (error) {
        if (error instanceof AppError) throw error;
        throw fail(error, ctx);
      }
    },

    async stream(messages, { signal, onDelta } = {}) {
      // Длинный ответ по частям может идти дольше обычного.
      const ctx = withTimeout(signal, timeoutMs * 2);
      try {
        // Повтор возможен только до первого куска: начатый ответ не перезапускаем.
        const stream = await withRetry((m, sig) => client.models.generateContentStream(request(messages, sig, m)), ctx.signal);
        let text = '';
        let usage;
        let last;
        for await (const chunk of stream) {
          last = chunk;
          const delta = chunk.text;
          if (delta) {
            text += delta;
            onDelta?.(delta);
          }
          if (chunk.usageMetadata) usage = chunk.usageMetadata;
        }
        if (!text.trim()) checkBlocked(last);
        return { text: text.trim(), usage: usageOf(usage) };
      } catch (error) {
        if (error instanceof AppError) throw error;
        throw fail(error, ctx);
      }
    },
  };
}

/** Ошибки Gemini API → понятные AppError. */
export function mapGeminiError(error) {
  if (error instanceof AppError) return error;

  if (error instanceof ApiError) {
    const status = error.status ?? 0;
    const message = String(error.message ?? '');
    // Неверный ключ Gemini возвращает 400 «API key not valid».
    if (status === 401 || status === 403 || /API key not valid|API_KEY_INVALID|PERMISSION_DENIED/i.test(message)) {
      return new AppError(502, 'AI_AUTH_ERROR', 'Сервер неправильно настроен: проблема с ключом Gemini', { cause: error });
    }
    if (status === 429) {
      return new AppError(503, 'AI_RATE_LIMIT', 'Исчерпан лимит запросов к Gemini. Подождите немного и повторите', {
        cause: error,
        retryAfter: 30,
      });
    }
    if (status === 400) {
      return new AppError(400, 'AI_BAD_REQUEST', 'AI не смог обработать запрос. Измените сообщение или изображение', {
        cause: error,
      });
    }
    if (status === 504) {
      return new AppError(504, 'AI_TIMEOUT', 'AI слишком долго отвечает. Попробуйте ещё раз', { cause: error });
    }
    if (status >= 500) {
      return new AppError(502, 'AI_UNAVAILABLE', 'Сервис AI временно недоступен. Попробуйте позже', { cause: error });
    }
  }
  // Сетевые сбои fetch (нет связи с Google, DNS и т. п.)
  if (error?.name === 'TypeError' && /fetch failed|network/i.test(String(error.message))) {
    return new AppError(502, 'AI_UNAVAILABLE', 'Сервис AI временно недоступен. Попробуйте позже', { cause: error });
  }
  return new AppError(500, 'INTERNAL_ERROR', 'Внутренняя ошибка сервера. Попробуйте позже', { cause: error });
}
