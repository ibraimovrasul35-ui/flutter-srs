import fs from 'node:fs';

import { createApp } from './app.js';
import { loadConfig } from './config.js';
import { createLogger } from './logger.js';
import { createGeminiService } from './services/geminiService.js';
import { createOpenAIService } from './services/openaiService.js';
import { createFirestoreStore } from './storage/firestoreStore.js';

const logger = createLogger({ file: process.env.LOG_FILE ?? './logs/requests.log' });

function withTimeout(promise, ms, message) {
  return Promise.race([promise, new Promise((_, reject) => setTimeout(() => reject(new Error(message)), ms))]);
}

let config;
let ai;
let store;
try {
  config = loadConfig();

  // AI-провайдер: Gemini (по умолчанию) или OpenAI — переключается в .env.
  ai =
    config.provider === 'openai'
      ? createOpenAIService(config.openai)
      : createGeminiService({ ...config.gemini, logger });
  if (ai.check) await withTimeout(ai.check(), 15_000, 'AI-сервис не ответил за 15 секунд');

  const credentials = process.env.GOOGLE_APPLICATION_CREDENTIALS;
  if (!credentials) throw new Error('GOOGLE_APPLICATION_CREDENTIALS не задан (путь к ключу сервисного аккаунта Firebase).');
  if (!fs.existsSync(credentials)) throw new Error(`Файл ключа Firebase не найден: ${credentials}`);
  store = createFirestoreStore();
  await withTimeout(store.ping(), 15_000, 'Firestore не ответил за 15 секунд');
} catch (error) {
  logger.error('startup_failed', { error: error.message ?? String(error) });
  process.exit(1);
}

const app = createApp({ store, ai, config, logger });

// 0.0.0.0 — чтобы сервер был доступен с эмулятора (10.0.2.2) и телефона в той же сети.
app.listen(config.port, '0.0.0.0', () => {
  logger.info('server_started', { port: config.port, provider: config.provider, model: ai.model });
});
