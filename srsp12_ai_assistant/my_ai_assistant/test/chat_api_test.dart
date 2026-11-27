import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ai_assistant/core/app_error.dart';
import 'package:my_ai_assistant/data/chat_api.dart';
import 'package:my_ai_assistant/data/models.dart';

/// HTTP-адаптер, который отвечает заранее заданными байтами — как backend.
class _FakeAdapter implements HttpClientAdapter {
  final int status;
  final List<String> chunks;
  RequestOptions? lastRequest;

  _FakeAdapter(this.status, this.chunks);

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    lastRequest = options;
    return ResponseBody(
      Stream.fromIterable(chunks.map((c) => Uint8List.fromList(utf8.encode(c)))),
      status,
      headers: {
        Headers.contentTypeHeader: [
          status == 200 ? 'text/event-stream' : 'application/json'
        ],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _msg(String id, String role, String text) => {
      'id': id,
      'role': role,
      'content': text,
      'hasImage': false,
      'createdAt': '2026-11-20T10:00:00.000Z',
    };

void main() {
  DioChatApi apiWith(_FakeAdapter adapter) {
    final dio = DioChatApi.createDio(clientId: 'test-client', baseUrl: 'http://x');
    dio.httpClientAdapter = adapter;
    return DioChatApi(dio);
  }

  const request = ChatRequest(message: 'Что такое Flutter?', role: 'teacher');

  test('streaming: meta → delta → done', () async {
    final done = {
      'success': true,
      'reply': 'Flutter — фреймворк',
      'conversationId': 'conv_1',
      'role': 'teacher',
      'title': 'Что такое Flutter?',
      'userMessage': _msg('m1', 'user', 'Что такое Flutter?'),
      'message': _msg('m2', 'assistant', 'Flutter — фреймворк'),
    };
    final adapter = _FakeAdapter(200, [
      'event: meta\ndata: {"conversationId":"conv_1"}\n\n',
      'event: delta\ndata: {"text":"Flutter — "}\n\n: ping\n\n',
      'event: delta\ndata: {"text":"фреймворк"}\n\n',
      'event: done\ndata: ${jsonEncode(done)}\n\n',
    ]);

    final events = await apiWith(adapter).streamMessage(request).toList();

    expect(events.first, isA<StreamStarted>());
    expect(events.whereType<StreamDelta>().map((d) => d.text).join(),
        'Flutter — фреймворк');
    final reply = (events.last as StreamDone).reply;
    expect(reply.conversationId, 'conv_1');
    expect(reply.message.text, 'Flutter — фреймворк');
    // Ключа OpenAI в запросе нет — только id устройства.
    expect(adapter.lastRequest!.headers['X-Client-Id'], 'test-client');
    expect(adapter.lastRequest!.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')));
  });

  test('streaming: ошибка до начала потока (429) → AppError с текстом сервера',
      () async {
    final adapter = _FakeAdapter(429, [
      jsonEncode({
        'success': false,
        'error': {'code': 'RATE_LIMITED', 'message': 'Подождите 20 сек.', 'retryAfter': 20},
      }),
    ]);

    await expectLater(
      apiWith(adapter).streamMessage(request).toList(),
      throwsA(isA<AppError>()
          .having((e) => e.kind, 'kind', ErrorKind.rateLimited)
          .having((e) => e.message, 'message', 'Подождите 20 сек.')),
    );
  });

  test('streaming: событие error в середине потока', () async {
    final adapter = _FakeAdapter(200, [
      'event: meta\ndata: {"conversationId":"conv_1"}\n\n',
      'event: error\ndata: {"status":504,"code":"AI_TIMEOUT","message":"AI слишком долго отвечает"}\n\n',
    ]);

    await expectLater(
      apiWith(adapter).streamMessage(request).toList(),
      throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.timeout)),
    );
  });

  test('streaming: поток оборвался без done → ошибка, а не «успех»', () async {
    final adapter = _FakeAdapter(200, [
      'event: meta\ndata: {"conversationId":"conv_1"}\n\n',
      'event: delta\ndata: {"text":"Начало"}\n\n',
    ]);

    await expectLater(
        apiWith(adapter).streamMessage(request).toList(), throwsA(isA<AppError>()));
  });

  test('запрос содержит message, role, conversationId и картинку в base64',
      () {
    final json = ChatRequest(
      message: 'Что на фото?',
      role: 'assistant',
      conversationId: 'conv_001',
      image: ImageAttachment(Uint8List.fromList([1, 2, 3]), 'image/png'),
    ).toJson();

    expect(json['conversationId'], 'conv_001');
    expect(json['image'], {'mimeType': 'image/png', 'data': 'AQID'});
    expect(request.toJson().containsKey('conversationId'), isFalse);
  });
}
