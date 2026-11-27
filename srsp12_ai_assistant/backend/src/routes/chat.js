import { Router } from 'express';

import { AppError } from '../errors.js';
import { chatRequestSchema, parse } from '../validation.js';

/**
 * POST /api/chat         — обычный ответ одним JSON
 * POST /api/chat/stream  — ответ по частям (Server-Sent Events)
 */
export function chatRouter({ chat, ai, logger }) {
  const router = Router();

  /** AbortController, который срабатывает, если клиент закрыл соединение. */
  function abortOnClose(res) {
    const controller = new AbortController();
    res.on('close', () => {
      if (!res.writableEnded) controller.abort();
    });
    return controller;
  }

  function logAi(req, prepared, result, startedAt, streamed) {
    logger.info('ai_completion', {
      requestId: req.id,
      conversationId: prepared.conversation.id,
      role: prepared.role,
      provider: ai.provider ?? 'openai',
      model: ai.model,
      streamed,
      contextMessages: prepared.contextSize,
      hasImage: prepared.userMessage.hasImage,
      inputTokens: result.usage?.inputTokens,
      outputTokens: result.usage?.outputTokens,
      durationMs: Date.now() - startedAt,
    });
  }

  router.post('/', async (req, res) => {
    const body = parse(chatRequestSchema, req.body);
    const prepared = await chat.prepare({ clientId: req.clientId, body });
    res.locals.conversationId = prepared.conversation.id;

    const startedAt = Date.now();
    const controller = abortOnClose(res);
    const result = await ai.complete(prepared.aiMessages, { signal: controller.signal });
    logAi(req, prepared, result, startedAt, false);
    const saved = await chat.finish(prepared, result);

    res.json({
      success: true,
      reply: saved.assistantMessage.content,
      conversationId: saved.conversation.id,
      role: saved.conversation.role,
      title: saved.conversation.title,
      userMessage: saved.userMessage,
      message: saved.assistantMessage,
    });
  });

  router.post('/stream', async (req, res) => {
    // Ошибки до начала потока (валидация, чужой диалог) — обычным JSON.
    const body = parse(chatRequestSchema, req.body);
    const prepared = await chat.prepare({ clientId: req.clientId, body });
    res.locals.conversationId = prepared.conversation.id;

    res.status(200).set({
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      Connection: 'keep-alive',
      'X-Accel-Buffering': 'no',
    });
    res.flushHeaders();

    const send = (event, data) => {
      if (!res.writableEnded) res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
    };
    // Комментарий-пинг, чтобы прокси и клиент не закрыли «тихое» соединение.
    const ping = setInterval(() => !res.writableEnded && res.write(': ping\n\n'), 15_000);
    const controller = abortOnClose(res);
    const startedAt = Date.now();

    send('meta', { conversationId: prepared.conversation.id, role: prepared.role, title: prepared.conversation.title });
    try {
      const result = await ai.stream(prepared.aiMessages, {
        signal: controller.signal,
        onDelta: (text) => send('delta', { text }),
      });
      logAi(req, prepared, result, startedAt, true);
      const saved = await chat.finish(prepared, result);
      send('done', {
        success: true,
        reply: saved.assistantMessage.content,
        conversationId: saved.conversation.id,
        role: saved.conversation.role,
        title: saved.conversation.title,
        userMessage: saved.userMessage,
        message: saved.assistantMessage,
      });
    } catch (err) {
      const error = err instanceof AppError ? err : new AppError(500, 'INTERNAL_ERROR', 'Внутренняя ошибка сервера', { cause: err });
      res.locals.errorCode = error.code;
      if (error.code === 'CLIENT_CLOSED') {
        logger.info('stream_closed_by_client', { requestId: req.id });
      } else {
        logger.error('stream_error', { requestId: req.id, code: error.code, cause: error.cause?.message });
        send('error', { status: error.status, ...error.toJSON().error });
      }
    } finally {
      clearInterval(ping);
      res.end();
    }
  });

  return router;
}
