import { applicationDefault, getApps, initializeApp } from 'firebase-admin/app';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

/**
 * История диалогов в Cloud Firestore.
 *
 *   ai_conversations/{conversationId}
 *       clientId, title, role, createdAt, updatedAt, messageCount
 *   ai_conversations/{conversationId}/messages/{messageId}
 *       role ('user' | 'assistant'), content, hasImage, createdAt,
 *       inputTokens, outputTokens (у ответов AI)
 *
 * Даты хранятся строками ISO-8601: их легко сортировать и отдавать клиенту.
 * Сами изображения не сохраняются (лимит документа Firestore — 1 МБ),
 * только отметка hasImage.
 */
export function createFirestoreStore() {
  if (!getApps().length) {
    // Ключ сервисного аккаунта: переменная GOOGLE_APPLICATION_CREDENTIALS
    initializeApp({ credential: applicationDefault() });
  }
  const db = getFirestore();
  const conversations = db.collection('ai_conversations');
  const messagesOf = (id) => conversations.doc(id).collection('messages');

  return {
    /** Проверка подключения при старте сервера. */
    async ping() {
      await conversations.limit(1).get();
    },

    async getConversation(id) {
      const snap = await conversations.doc(id).get();
      return snap.exists ? { id: snap.id, ...snap.data() } : null;
    },

    async listConversations(clientId) {
      // Только равенство — составной индекс не нужен, сортируем в памяти.
      const snap = await conversations.where('clientId', '==', clientId).limit(200).get();
      return snap.docs
        .map((d) => ({ id: d.id, ...d.data() }))
        .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
    },

    async getMessages(conversationId, { limit } = {}) {
      let query = messagesOf(conversationId).orderBy('createdAt', limit ? 'desc' : 'asc');
      if (limit) query = query.limit(limit);
      const snap = await query.get();
      const list = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
      return limit ? list.reverse() : list;
    },

    /** Вопрос и ответ сохраняются одной транзакцией (batch). */
    async saveExchange(conversation, newMessages) {
      const batch = db.batch();
      const { id, ...data } = conversation;
      batch.set(
        conversations.doc(id),
        { ...data, messageCount: FieldValue.increment(newMessages.length) },
        { merge: true },
      );
      for (const { id: messageId, ...message } of newMessages) {
        batch.set(messagesOf(id).doc(messageId), message);
      }
      await batch.commit();
    },

    async deleteConversation(id) {
      await db.recursiveDelete(conversations.doc(id));
    },
  };
}
