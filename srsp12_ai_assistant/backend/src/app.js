import express from 'express';

import {
  chatRateLimit,
  errorHandler,
  notFoundRoute,
  requestLogger,
  requireClientId,
} from './middleware/common.js';
import { publicRoles } from './roles.js';
import { chatRouter } from './routes/chat.js';
import { conversationsRouter } from './routes/conversations.js';
import { createChatService } from './services/chatService.js';

/**
 * Сборка Express-приложения. Хранилище ([store]) и AI-сервис ([ai])
 * передаются снаружи: в работе это Firestore и Gemini (или OpenAI), в тестах — заглушки.
 */
export function createApp({ store, ai, config, logger }) {
  const chat = createChatService({ store, ai, contextMessages: config.contextMessages, logger });
  const app = express();

  app.disable('x-powered-by');
  app.set('trust proxy', 'loopback');
  app.use(requestLogger(logger));
  app.use(express.json({ limit: '8mb' }));

  app.get('/api/health', (_req, res) => {
    res.json({ success: true, status: 'ok', provider: ai.provider ?? 'openai', model: ai.model, time: new Date().toISOString() });
  });
  app.get('/api/roles', (_req, res) => res.json({ success: true, roles: publicRoles() }));

  app.use('/api/chat', requireClientId, chatRateLimit(config.rateLimitPerMinute), chatRouter({ chat, ai, logger }));
  app.use('/api/conversations', requireClientId, conversationsRouter({ chat }));

  app.use(notFoundRoute);
  app.use(errorHandler(logger));
  return app;
}
