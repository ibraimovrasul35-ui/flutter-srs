import 'dotenv/config';

/** Все настройки берутся из переменных окружения (.env). */
export function loadConfig(env = process.env) {
  const int = (name, fallback) => {
    const raw = env[name];
    if (raw === undefined || raw === '') return fallback;
    const value = Number.parseInt(raw, 10);
    if (Number.isNaN(value)) throw new Error(`${name} должно быть числом, получено "${raw}"`);
    return value;
  };

  const provider = (env.AI_PROVIDER || 'gemini').toLowerCase();
  if (!['gemini', 'openai'].includes(provider)) {
    throw new Error(`AI_PROVIDER должен быть gemini или openai, получено "${env.AI_PROVIDER}"`);
  }

  return {
    port: int('PORT', 3000),
    provider,
    gemini: {
      apiKey: env.GEMINI_API_KEY ?? '',
      model: env.GEMINI_MODEL || 'gemini-3.5-flash',
      fallbackModel: env.GEMINI_FALLBACK_MODEL ?? 'gemini-flash-lite-latest',
      apiVersion: env.GEMINI_API_VERSION || 'v1beta',
      timeoutMs: int('AI_TIMEOUT_MS', 60_000),
      maxOutputTokens: int('AI_MAX_OUTPUT_TOKENS', 8192),
    },
    openai: {
      apiKey: env.OPENAI_API_KEY ?? '',
      model: env.OPENAI_MODEL || 'gpt-5.4-mini',
      timeoutMs: int('AI_TIMEOUT_MS', 60_000),
      maxOutputTokens: int('AI_MAX_OUTPUT_TOKENS', 8192),
    },
    contextMessages: int('CONTEXT_MESSAGES', 20),
    rateLimitPerMinute: int('RATE_LIMIT_PER_MINUTE', 20),
    logFile: env.LOG_FILE ?? './logs/requests.log',
  };
}
