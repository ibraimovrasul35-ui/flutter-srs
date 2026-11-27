import { randomUUID } from 'node:crypto';

import { AppError, notFound } from '../errors.js';
import { DEFAULT_ROLE, systemPrompt } from '../roles.js';

const shortId = () => randomUUID().replaceAll('-', '').slice(0, 16);
export const newConversationId = () => `conv_${shortId()}`;
const newMessageId = () => `msg_${shortId()}`;

const DEFAULT_IMAGE_QUESTION = 'Опиши, что изображено на этой картинке.';

function makeTitle(body) {
  const text = body.message || (body.image ? 'Вопрос по изображению' : 'Новый диалог');
  const oneLine = text.replace(/\s+/g, ' ').trim();
  return oneLine.length > 48 ? `${oneLine.slice(0, 47)}…` : oneLine;
}

/**
 * Логика чата: контекст диалога, System Prompt роли, сохранение истории.
 * Не зависит от Express — получает хранилище и AI-сервис извне.
 */
export function createChatService({ store, ai, contextMessages, logger }) {
  async function db(action, fn) {
    try {
      return await fn();
    } catch (error) {
      if (error instanceof AppError) throw error;
      logger.error('db_error', { action, error: error.message });
      throw new AppError(500, 'DB_ERROR', 'Не удалось обратиться к базе данных. Попробуйте позже', {
        cause: error,
      });
    }
  }

  return {
    /**
     * Готовит запрос к AI: находит (или заводит) диалог, берёт последние
     * [contextMessages] сообщений как контекст и добавляет новый вопрос.
     */
    async prepare({ clientId, body }) {
      let conversation = body.conversationId
        ? await db('get_conversation', () => store.getConversation(body.conversationId))
        : null;
      // Чужой диалог выглядит как несуществующий.
      if (conversation && conversation.clientId !== clientId) throw notFound();

      const now = new Date().toISOString();
      const isNew = !conversation;
      if (isNew) {
        conversation = {
          id: body.conversationId ?? newConversationId(),
          clientId,
          title: makeTitle(body),
          role: body.role ?? DEFAULT_ROLE,
          createdAt: now,
          updatedAt: now,
          messageCount: 0,
        };
      }
      const role = body.role ?? conversation.role ?? DEFAULT_ROLE;

      const history = isNew
        ? []
        : await db('get_messages', () => store.getMessages(conversation.id, { limit: contextMessages }));

      const text = body.message || DEFAULT_IMAGE_QUESTION;
      const userContent = body.image
        ? [
            { type: 'text', text },
            {
              type: 'image_url',
              image_url: { url: `data:${body.image.mimeType};base64,${body.image.data.replace(/\s/g, '')}` },
            },
          ]
        : text;

      const aiMessages = [
        { role: 'system', content: systemPrompt(role) },
        ...history.map((m) => ({
          role: m.role,
          content: m.hasImage ? `${m.content || DEFAULT_IMAGE_QUESTION}\n[к сообщению было приложено изображение]` : m.content,
        })),
        { role: 'user', content: userContent },
      ];

      const userMessage = {
        id: newMessageId(),
        role: 'user',
        content: body.message,
        hasImage: Boolean(body.image),
        createdAt: now,
      };

      return { conversation, role, aiMessages, userMessage, contextSize: history.length };
    },

    /**
     * Сохраняет вопрос и ответ одной операцией — только после успешного
     * ответа AI. Если запрос сорвался, в истории не остаётся «вопроса без ответа»,
     * и повтор из приложения не создаёт дублей.
     */
    async finish(prepared, result) {
      if (!result.text) {
        throw new AppError(502, 'AI_EMPTY_REPLY', 'AI вернул пустой ответ. Попробуйте переформулировать вопрос');
      }
      const now = new Date(Math.max(Date.now(), Date.parse(prepared.userMessage.createdAt) + 1)).toISOString();
      const assistantMessage = {
        id: newMessageId(),
        role: 'assistant',
        content: result.text,
        hasImage: false,
        createdAt: now,
        model: ai.model ?? null,
        inputTokens: result.usage?.inputTokens ?? 0,
        outputTokens: result.usage?.outputTokens ?? 0,
      };
      const conversation = { ...prepared.conversation, role: prepared.role, updatedAt: now };
      await db('save_exchange', () => store.saveExchange(conversation, [prepared.userMessage, assistantMessage]));
      return { conversation, userMessage: prepared.userMessage, assistantMessage };
    },

    async listConversations(clientId) {
      const list = await db('list_conversations', () => store.listConversations(clientId));
      return list.map(publicConversation);
    },

    async getConversation(clientId, id) {
      const conversation = await db('get_conversation', () => store.getConversation(id));
      if (!conversation || conversation.clientId !== clientId) throw notFound();
      const messages = await db('get_messages', () => store.getMessages(id));
      return { conversation: publicConversation(conversation), messages: messages.map(publicMessage) };
    },

    async deleteConversation(clientId, id) {
      const conversation = await db('get_conversation', () => store.getConversation(id));
      if (!conversation || conversation.clientId !== clientId) throw notFound();
      await db('delete_conversation', () => store.deleteConversation(id));
    },
  };
}

export function publicConversation(c) {
  return {
    id: c.id,
    title: c.title,
    role: c.role,
    createdAt: c.createdAt,
    updatedAt: c.updatedAt,
    messageCount: c.messageCount ?? 0,
  };
}

export function publicMessage(m) {
  return {
    id: m.id,
    role: m.role,
    content: m.content,
    hasImage: Boolean(m.hasImage),
    createdAt: m.createdAt,
  };
}
