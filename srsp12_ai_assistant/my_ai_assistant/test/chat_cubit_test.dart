import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_ai_assistant/core/app_error.dart';
import 'package:my_ai_assistant/data/models.dart';
import 'package:my_ai_assistant/presentation/chat/chat_cubit.dart';

import 'fakes.dart';

void main() {
  late FakeChatApi api;
  late FakeConnectivity connectivity;
  late ChatCubit cubit;

  Future<ChatCubit> build({bool streaming = true}) async {
    final c = ChatCubit(api: api, connectivity: connectivity);
    await c.init();
    if (!streaming) c.toggleStreaming();
    return c;
  }

  setUp(() {
    api = FakeChatApi();
    connectivity = FakeConnectivity();
  });
  tearDown(() => cubit.close());

  test('новый чат — Empty', () async {
    cubit = await build();
    expect(cubit.state.isEmpty, isTrue);
  });

  for (final streaming in [true, false]) {
    test('успешная отправка (streaming: $streaming): вопрос + ответ, '
        'сигнал очистить поле', () async {
      cubit = await build(streaming: streaming);

      await cubit.send('  Что такое Flutter?  ');

      final s = cubit.state;
      expect(s.messages.map((m) => m.author),
          [MessageAuthor.user, MessageAuthor.assistant]);
      expect(s.messages.first.text, 'Что такое Flutter?');
      expect(s.messages.first.status, MessageStatus.sent);
      expect(s.messages.last.text, api.answer);
      expect(s.conversationId, 'conv_test');
      expect(s.sentCount, 1);
      expect(s.lastSentText, 'Что такое Flutter?');
      expect(s.isSending, isFalse);
    });
  }

  test('streaming: «AI печатает…», затем текст появляется по частям',
      () async {
    cubit = await build();
    final typing = <bool>[];
    final partial = <String>[];
    final sub = cubit.stream.listen((s) {
      typing.add(s.isTyping);
      final last = s.messages.isEmpty ? null : s.messages.last;
      if (last != null && last.id == 'streaming') partial.add(last.text);
    });

    await cubit.send('Привет');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(typing.first, isTrue);
    expect(partial.length, greaterThan(1));
    expect(partial.first.length, lessThan(partial.last.length));
  });

  test('пока запрос идёт, повторно отправить нельзя', () async {
    api.gate = Completer<void>();
    cubit = await build();

    final first = cubit.send('Вопрос 1');
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.isSending, isTrue);
    await cubit.send('Вопрос 2');
    await cubit.retry();
    api.gate!.complete();
    await first;

    expect(api.requests, hasLength(1));
  });

  test('ошибка сервера: сообщение не теряется, «Повторить» без дублей',
      () async {
    api.nextError = const AppError(ErrorKind.server, 'Сервер временно недоступен');
    cubit = await build();

    await cubit.send('Важный вопрос');

    expect(cubit.state.error?.kind, ErrorKind.server);
    expect(cubit.state.failedMessage?.text, 'Важный вопрос');
    expect(cubit.state.sentCount, 0); // поле ввода не очищается
    expect(cubit.state.messages, hasLength(1)); // частичный ответ убран

    api.nextError = null;
    await cubit.retry();

    expect(cubit.state.error, isNull);
    expect(cubit.state.messages.map((m) => m.text),
        ['Важный вопрос', api.answer]);
    expect(api.requests.map((r) => r.message), ['Важный вопрос', 'Важный вопрос']);
  });

  test('Timeout', () async {
    api.nextError = AppError.timeout;
    cubit = await build();

    await cubit.send('Долгий вопрос');

    expect(cubit.state.error?.kind, ErrorKind.timeout);
    expect(cubit.state.error?.isRetryable, isTrue);
  });

  test('Offline: запрос не отправляется, ошибка Offline, после появления '
      'сети ошибка исчезает', () async {
    connectivity.online = false;
    cubit = await build();
    expect(cubit.state.isOffline, isTrue);

    await cubit.send('Вопрос без сети');

    expect(api.requests, isEmpty);
    expect(cubit.state.error?.kind, ErrorKind.offline);
    expect(cubit.state.sentCount, 0);

    connectivity.set(true);
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.isOffline, isFalse);
    expect(cubit.state.error, isNull);
  });

  test('сервер недоступен при выключенной сети → Offline', () async {
    api.nextError = AppError.unreachable;
    cubit = await build();
    connectivity.online = false; // сеть пропала во время запроса

    await cubit.send('Вопрос');

    expect(cubit.state.error?.kind, ErrorKind.offline);
  });

  test('картинка и роль уходят в запрос, после успеха картинка снимается',
      () async {
    cubit = await build();
    cubit.setRole('programmer');
    cubit.attachImage(ImageAttachment(Uint8List.fromList([1, 2, 3]), 'image/jpeg'));

    await cubit.send('');

    expect(api.requests.single.role, 'programmer');
    expect(api.requests.single.image?.mimeType, 'image/jpeg');
    expect(cubit.state.attachment, isNull);
    expect(cubit.state.messages.first.image, isNotNull);
  });

  test('слишком длинное сообщение — ошибка без запроса', () async {
    cubit = await build();
    await cubit.send('a' * 4001);
    expect(api.requests, isEmpty);
    expect(cubit.state.error?.kind, ErrorKind.validation);
  });

  test('открытие диалога из истории: Loading → сообщения и роль', () async {
    api.conversations = [
      Conversation(
        id: 'conv_old',
        title: 'Старый диалог',
        role: 'translator',
        createdAt: DateTime(2026, 11, 1),
        updatedAt: DateTime(2026, 11, 1),
        messageCount: 2,
      ),
    ];
    cubit = ChatCubit(api: api, connectivity: connectivity, conversationId: 'conv_old');
    expect(cubit.state.status, ChatStatus.loading);

    await cubit.init();

    expect(cubit.state.status, ChatStatus.ready);
    expect(cubit.state.roleId, 'translator');
    expect(cubit.state.messages, hasLength(2));

    await cubit.send('Продолжим');
    expect(api.requests.single.conversationId, 'conv_old');
  });
}
