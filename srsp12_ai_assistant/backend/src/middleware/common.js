import { randomUUID } from 'node:crypto';

import { ipKeyGenerator, rateLimit } from 'express-rate-limit';

import { AppError } from '../errors.js';

/** Журнал каждого запроса: метод, путь, статус, время, клиент, диалог. */
export function requestLogger(logger) {
  return (req, res, next) => {
    const started = process.hrtime.bigint();
    req.id = randomUUID();
    res.setHeader('X-Request-Id', req.id);
    res.on('finish', () => {
      const durationMs = Number(process.hrtime.bigint() - started) / 1e6;
      const level = res.statusCode >= 500 ? 'error' : res.statusCode >= 400 ? 'warn' : 'info';
      logger[level]('request', {
        requestId: req.id,
        method: req.method,
        path: req.originalUrl.split('?')[0],
        status: res.statusCode,
        durationMs: Math.round(durationMs),
        clientId: req.clientId,
        conversationId: res.locals.conversationId,
        errorCode: res.locals.errorCode,
        ip: req.ip,
      });
    });
    next();
  };
}

/**
 * Анонимный идентификатор устройства (заголовок X-Client-Id). Приложение
 * создаёт его при первом запуске; по нему разделяются истории разных устройств.
 */
export function requireClientId(req, _res, next) {
  const id = req.get('X-Client-Id');
  if (!id || !/^[A-Za-z0-9_-]{8,64}$/.test(id)) {
    return next(new AppError(400, 'MISSING_CLIENT_ID', 'Не передан корректный заголовок X-Client-Id'));
  }
  req.clientId = id;
  next();
}

/** Не больше [perMinute] запросов к AI в минуту на одно устройство. */
export function chatRateLimit(perMinute) {
  return rateLimit({
    windowMs: 60_000,
    limit: perMinute,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => req.clientId ?? ipKeyGenerator(req.ip),
    handler: (req, res, next, options) => {
      const retryAfter = Math.ceil((req.rateLimit.resetTime - Date.now()) / 1000) || 60;
      next(
        new AppError(
          options.statusCode,
          'RATE_LIMITED',
          `Слишком много запросов. Подождите ${retryAfter} сек.`,
          { retryAfter },
        ),
      );
    },
  });
}

export function notFoundRoute(_req, _res, next) {
  next(new AppError(404, 'ROUTE_NOT_FOUND', 'Такого адреса API нет'));
}

/** Единый формат ошибок: { success: false, error: { code, message } }. */
export function errorHandler(logger) {
  // eslint-disable-next-line no-unused-vars
  return (err, req, res, _next) => {
    let error = err;
    if (!(error instanceof AppError)) {
      if (err.type === 'entity.too.large') {
        error = new AppError(413, 'PAYLOAD_TOO_LARGE', 'Запрос слишком большой (уменьшите изображение)');
      } else if (err.type === 'entity.parse.failed') {
        error = new AppError(400, 'INVALID_JSON', 'Тело запроса — некорректный JSON');
      } else {
        error = new AppError(500, 'INTERNAL_ERROR', 'Внутренняя ошибка сервера. Попробуйте позже', { cause: err });
      }
    }
    res.locals.errorCode = error.code;
    if (error.status >= 500 || error.cause) {
      logger.error('error', {
        requestId: req.id,
        code: error.code,
        cause: error.cause?.message ?? String(err?.message ?? err),
      });
    }
    if (error.retryAfter) res.setHeader('Retry-After', String(error.retryAfter));
    if (res.headersSent) return res.end();
    res.status(error.status).json(error.toJSON());
  };
}
