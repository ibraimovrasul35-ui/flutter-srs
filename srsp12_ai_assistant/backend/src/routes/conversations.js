import { Router } from 'express';

import { conversationIdSchema, parse } from '../validation.js';

/** История диалогов текущего устройства. */
export function conversationsRouter({ chat }) {
  const router = Router();

  router.get('/', async (req, res) => {
    const conversations = await chat.listConversations(req.clientId);
    res.json({ success: true, conversations });
  });

  router.get('/:id', async (req, res) => {
    const id = parse(conversationIdSchema, req.params.id);
    res.locals.conversationId = id;
    const data = await chat.getConversation(req.clientId, id);
    res.json({ success: true, ...data });
  });

  router.delete('/:id', async (req, res) => {
    const id = parse(conversationIdSchema, req.params.id);
    res.locals.conversationId = id;
    await chat.deleteConversation(req.clientId, id);
    res.json({ success: true, conversationId: id });
  });

  return router;
}
