import assert from 'node:assert/strict';
import { beforeEach, describe, it } from 'node:test';

import OpenAI from 'openai';
import request from 'supertest';

import { createApp } from '../src/app.js';
import { loadConfig } from '../src/config.js';
import { mapOpenAIError } from '../src/errors.js';
import { createLogger } from '../src/logger.js';
import { createMemoryStore } from '../src/storage/memoryStore.js';

/**
 * Автотесты backend. Вместо OpenAI — фейк с тем же интерфейсом,
 * вместо Firestore — хранилище в памяти. Сеть и ключи не нужны.
 */
function fakeAi() {
  const ai = {
    model: 'fake-model',
    calls: [],
    reply: 'Flutter — это UI-фреймворк от Google.',
    error: null,
    async complete(messages) {
      ai.calls.push(messages);
      if (ai.error) throw ai.error;
      return { text: ai.reply, usage: { inputTokens: 10, outputTokens: 5 } };
    },
    async stream(messages, { onDelta }) {
      ai.calls.push(messages);
      if (ai.error) throw ai.error;
      for (const part of ai.reply.match(/.{1,8}/gs)) onDelta(part);
      return { text: ai.reply, usage: { inputTokens: 10, outputTokens: 5 } };
    },
  };
  return ai;
}

const CLIENT = 'test-client-1';

describe('backend «Мой AI-помощник»', () => {
  let ai;
  let app;

  beforeEach(() => {
    ai = fakeAi();
    const config = { ...loadConfig({}), rateLimitPerMinute: 5 };
    app = createApp({ store: createMemoryStore(), ai, config, logger: createLogger({ silent: true }) });
  });

  const chat = (body, client = CLIENT) =>
    request(app).post('/api/chat').set('X-Client-Id', client).send(body);

  it('POST /api/chat: ответ в формате задания', async () => {
    const res = await chat({ message: 'Что такое Flutter?', conversationId: 'conv_001' });

    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.equal(res.body.reply, ai.reply);
    assert.equal(res.body.conversationId, 'conv_001');
    assert.ok(res.headers['x-request-id']);
  });

  it('без conversationId сервер создаёт новый диалог', async () => {
    const res = await chat({ message: 'Привет' });

    assert.match(res.body.conversationId, /^conv_[a-f0-9]{16}$/);
  });

  it('System Prompt роли и контекст предыдущих сообщений уходят в OpenAI', async () => {
    await chat({ message: 'Первый вопрос', conversationId: 'conv_ctx' });
    await chat({ message: 'Второй вопрос', conversationId: 'conv_ctx', role: 'programmer' });

    const sent = ai.calls[1];
    assert.equal(sent[0].role, 'system');
    assert.match(sent[0].content, /Роль: опытный разработчик/);
    assert.deepEqual(
      sent.slice(1).map((m) => [m.role, m.content]),
      [
        ['user', 'Первый вопрос'],
        ['assistant', ai.reply],
        ['user', 'Второй вопрос'],
      ],
    );
  });

  it('изображение передаётся в OpenAI как image_url', async () => {
    const res = await chat({
      message: 'Что на фото?',
      image: { mimeType: 'image/jpeg', data: Buffer.from('fake-jpeg-bytes-123').toString('base64') },
    });

    assert.equal(res.status, 200);
    const user = ai.calls[0].at(-1);
    assert.equal(user.content[1].type, 'image_url');
    assert.match(user.content[1].image_url.url, /^data:image\/jpeg;base64,/);
    assert.equal(res.body.userMessage.hasImage, true);
  });

  describe('проверка входящих данных', () => {
    for (const [name, body] of [
      ['пустое сообщение', { message: '   ' }],
      ['слишком длинное', { message: 'a'.repeat(4001) }],
      ['неверный conversationId', { message: 'hi', conversationId: '../etc' }],
      ['неизвестная роль', { message: 'hi', role: 'hacker' }],
      ['message не строка', { message: 42 }],
    ]) {
      it(`${name} → 400 VALIDATION_ERROR, OpenAI не вызывается`, async () => {
        const res = await chat(body);
        assert.equal(res.status, 400);
        assert.equal(res.body.success, false);
        assert.equal(res.body.error.code, 'VALIDATION_ERROR');
        assert.equal(ai.calls.length, 0);
      });
    }

    it('битый JSON → 400 INVALID_JSON', async () => {
      const res = await request(app)
        .post('/api/chat')
        .set('X-Client-Id', CLIENT)
        .set('Content-Type', 'application/json')
        .send('{"message":');
      assert.equal(res.status, 400);
      assert.equal(res.body.error.code, 'INVALID_JSON');
    });

    it('без X-Client-Id → 400', async () => {
      const res = await request(app).post('/api/chat').send({ message: 'hi' });
      assert.equal(res.body.error.code, 'MISSING_CLIENT_ID');
    });
  });

  describe('ошибки OpenAI', () => {
    const cases = [
      [new OpenAI.APIConnectionTimeoutError(), 504, 'AI_TIMEOUT'],
      [new OpenAI.APIConnectionError({ message: 'ECONNRESET' }), 502, 'AI_UNAVAILABLE'],
      [OpenAI.APIError.generate(401, { error: { message: 'bad key' } }, 'bad key', new Headers()), 502, 'AI_AUTH_ERROR'],
      [OpenAI.APIError.generate(429, { error: { message: 'slow', code: 'rate_limit_exceeded' } }, 'slow', new Headers()), 503, 'AI_RATE_LIMIT'],
      [OpenAI.APIError.generate(429, { error: { message: 'pay', code: 'insufficient_quota' } }, 'pay', new Headers()), 503, 'AI_QUOTA_EXCEEDED'],
      [OpenAI.APIError.generate(500, { error: { message: 'boom' } }, 'boom', new Headers()), 502, 'AI_UNAVAILABLE'],
    ];
    for (const [error, status, code] of cases) {
      it(`${error.constructor.name} → ${status} ${code}, без технических деталей`, async () => {
        ai.error = mapOpenAIError(error);
        const res = await chat({ message: 'Вопрос', conversationId: 'conv_err' });

        assert.equal(res.status, status);
        assert.equal(res.body.error.code, code);
        assert.doesNotMatch(JSON.stringify(res.body), /bad key|boom|ECONNRESET|sk-/);
      });
    }

    it('после ошибки вопрос не сохраняется — повтор не создаёт дублей', async () => {
      ai.error = mapOpenAIError(new OpenAI.APIConnectionTimeoutError());
      await chat({ message: 'Вопрос', conversationId: 'conv_retry' });
      ai.error = null;
      await chat({ message: 'Вопрос', conversationId: 'conv_retry' });

      const res = await request(app).get('/api/conversations/conv_retry').set('X-Client-Id', CLIENT);
      assert.deepEqual(res.body.messages.map((m) => m.role), ['user', 'assistant']);
    });
  });

  it('rate limit: 6-й запрос за минуту → 429 RATE_LIMITED с Retry-After', async () => {
    for (let i = 0; i < 5; i++) assert.equal((await chat({ message: `q${i}` })).status, 200);
    const res = await chat({ message: 'ещё' });

    assert.equal(res.status, 429);
    assert.equal(res.body.error.code, 'RATE_LIMITED');
    assert.ok(Number(res.headers['retry-after']) > 0);
    // Лимит считается на устройство: другой клиент не заблокирован.
    assert.equal((await chat({ message: 'q' }, 'other-client-2')).status, 200);
  });

  it('streaming: meta → delta… → done, ответ сохраняется', async () => {
    const res = await request(app)
      .post('/api/chat/stream')
      .set('X-Client-Id', CLIENT)
      .send({ message: 'Расскажи', conversationId: 'conv_stream' })
      .buffer(true)
      .parse((r, cb) => {
        let data = '';
        r.on('data', (c) => (data += c));
        r.on('end', () => cb(null, data));
      });

    assert.match(res.headers['content-type'], /text\/event-stream/);
    const events = res.body
      .split('\n\n')
      .filter((b) => b.startsWith('event:'))
      .map((b) => ({ event: b.match(/^event: (\w+)/)[1], data: JSON.parse(b.match(/data: (.*)$/m)[1]) }));
    assert.equal(events[0].event, 'meta');
    assert.equal(events.at(-1).event, 'done');
    const text = events.filter((e) => e.event === 'delta').map((e) => e.data.text).join('');
    assert.equal(text, ai.reply);
    assert.ok(events.filter((e) => e.event === 'delta').length > 1);

    const saved = await request(app).get('/api/conversations/conv_stream').set('X-Client-Id', CLIENT);
    assert.equal(saved.body.messages.length, 2);
  });

  it('streaming: ошибка AI приходит событием error', async () => {
    ai.error = mapOpenAIError(new OpenAI.APIConnectionTimeoutError());
    const res = await request(app)
      .post('/api/chat/stream')
      .set('X-Client-Id', CLIENT)
      .send({ message: 'Расскажи' })
      .buffer(true)
      .parse((r, cb) => {
        let data = '';
        r.on('data', (c) => (data += c));
        r.on('end', () => cb(null, data));
      });
    assert.match(res.body, /event: error\ndata: .*"code":"AI_TIMEOUT"/);
  });

  describe('история диалогов', () => {
    it('список (новые сверху), открытие, удаление', async () => {
      await chat({ message: 'Первый диалог', conversationId: 'conv_a' });
      await chat({ message: 'Второй диалог', conversationId: 'conv_b', role: 'teacher' });

      const list = await request(app).get('/api/conversations').set('X-Client-Id', CLIENT);
      assert.deepEqual(list.body.conversations.map((c) => c.id), ['conv_b', 'conv_a']);
      assert.equal(list.body.conversations[0].title, 'Второй диалог');
      assert.equal(list.body.conversations[0].role, 'teacher');
      assert.ok(list.body.conversations[0].createdAt);

      const one = await request(app).get('/api/conversations/conv_a').set('X-Client-Id', CLIENT);
      assert.equal(one.body.messages[0].content, 'Первый диалог');

      const del = await request(app).delete('/api/conversations/conv_a').set('X-Client-Id', CLIENT);
      assert.equal(del.body.success, true);
      const after = await request(app).get('/api/conversations/conv_a').set('X-Client-Id', CLIENT);
      assert.equal(after.status, 404);
    });

    it('чужие диалоги не видны и не удаляются', async () => {
      await chat({ message: 'Секрет', conversationId: 'conv_mine' });

      const other = 'stranger-999';
      const list = await request(app).get('/api/conversations').set('X-Client-Id', other);
      assert.deepEqual(list.body.conversations, []);
      const del = await request(app).delete('/api/conversations/conv_mine').set('X-Client-Id', other);
      assert.equal(del.status, 404);
      const write = await chat({ message: 'Влезть', conversationId: 'conv_mine' }, other);
      assert.equal(write.status, 404);
    });
  });

  it('GET /api/roles и /api/health', async () => {
    const roles = await request(app).get('/api/roles');
    assert.deepEqual(
      roles.body.roles.map((r) => r.id),
      ['assistant', 'teacher', 'programmer', 'translator', 'consultant'],
    );
    assert.equal(roles.body.roles[0].prompt, undefined); // промпты наружу не отдаются
    const health = await request(app).get('/api/health');
    assert.equal(health.body.status, 'ok');
  });
});
