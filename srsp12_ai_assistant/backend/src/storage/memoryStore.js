/**
 * Хранилище в памяти. Используется ТОЛЬКО в автотестах, чтобы не
 * зависеть от Firestore. Реализует тот же интерфейс, что firestoreStore.
 */
export function createMemoryStore() {
  const conversations = new Map(); // id → conversation
  const messages = new Map(); // id → [message]

  const copy = (v) => structuredClone(v);

  return {
    async getConversation(id) {
      const c = conversations.get(id);
      return c ? copy(c) : null;
    },

    async listConversations(clientId) {
      return [...conversations.values()]
        .filter((c) => c.clientId === clientId)
        .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
        .map(copy);
    },

    async getMessages(conversationId, { limit } = {}) {
      const list = messages.get(conversationId) ?? [];
      return copy(limit ? list.slice(-limit) : list);
    },

    async saveExchange(conversation, newMessages) {
      const list = messages.get(conversation.id) ?? [];
      list.push(...newMessages);
      messages.set(conversation.id, list);
      conversations.set(conversation.id, { ...conversation, messageCount: list.length });
    },

    async deleteConversation(id) {
      conversations.delete(id);
      messages.delete(id);
    },
  };
}
