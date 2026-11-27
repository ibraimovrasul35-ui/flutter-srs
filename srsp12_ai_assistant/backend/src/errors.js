import OpenAI from 'openai';

/**
 * Ошибка, которую можно показать клиенту. [code] — машинный код для
 * приложения, [message] — понятный текст по-русски, [status] — HTTP-код.
 * Технические подробности ([cause]) идут только в журнал.
 */
export class AppError extends Error {
  constructor(status, code, message, { cause, details, retryAfter } = {}) {
    super(message, { cause });
    this.status = status;
    this.code = code;
    this.details = details;
    this.retryAfter = retryAfter;
  }

  toJSON() {
    return {
      success: false,
      error: {
        code: this.code,
        message: this.message,
        ...(this.details ? { details: this.details } : {}),
        ...(this.retryAfter ? { retryAfter: this.retryAfter } : {}),
      },
    };
  }
}

export const notFound = (what = 'Диалог') =>
  new AppError(404, 'NOT_FOUND', `${what} не найден`);

/** Ошибки OpenAI SDK → понятные AppError. */
export function mapOpenAIError(error) {
  if (error instanceof AppError) return error;

  if (error instanceof OpenAI.APIUserAbortError) {
    return new AppError(499, 'CLIENT_CLOSED', 'Запрос отменён клиентом', { cause: error });
  }
  if (error instanceof OpenAI.APIConnectionTimeoutError) {
    return new AppError(504, 'AI_TIMEOUT', 'AI слишком долго отвечает. Попробуйте ещё раз', {
      cause: error,
    });
  }
  if (error instanceof OpenAI.APIConnectionError) {
    return new AppError(502, 'AI_UNAVAILABLE', 'Сервис AI временно недоступен. Попробуйте позже', {
      cause: error,
    });
  }
  if (error instanceof OpenAI.APIError) {
    const status = error.status ?? 0;
    if (status === 401 || status === 403) {
      return new AppError(502, 'AI_AUTH_ERROR', 'Сервер неправильно настроен: проблема с ключом OpenAI', {
        cause: error,
      });
    }
    if (status === 429) {
      const quota = error.code === 'insufficient_quota';
      return new AppError(
        503,
        quota ? 'AI_QUOTA_EXCEEDED' : 'AI_RATE_LIMIT',
        quota
          ? 'Закончился баланс OpenAI на сервере'
          : 'AI сейчас перегружен запросами. Подождите немного и повторите',
        { cause: error, retryAfter: quota ? undefined : 20 },
      );
    }
    if (status === 400) {
      return new AppError(400, 'AI_BAD_REQUEST', 'AI не смог обработать запрос. Измените сообщение или изображение', {
        cause: error,
      });
    }
    if (status >= 500) {
      return new AppError(502, 'AI_UNAVAILABLE', 'Сервис AI временно недоступен. Попробуйте позже', {
        cause: error,
      });
    }
  }
  return new AppError(500, 'INTERNAL_ERROR', 'Внутренняя ошибка сервера. Попробуйте позже', { cause: error });
}
