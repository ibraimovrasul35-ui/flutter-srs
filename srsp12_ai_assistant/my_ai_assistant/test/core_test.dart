import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ai_assistant/core/app_error.dart';
import 'package:my_ai_assistant/core/sse.dart';

void main() {
  group('parseSse', () {
    test('события, ping-комментарии и UTF-8, разрезанный между чанками',
        () async {
      final bytes = utf8.encode(
          'event: meta\ndata: {"conversationId":"conv_1"}\n\n'
          ': ping\n\n'
          'event: delta\ndata: {"text":"Привет"}\n\n'
          'event: done\ndata: {"ok":true}\n\n');
      // Режем посередине кириллической буквы (2 байта).
      final cut = utf8.encode('event: delta\ndata: {"text":"П').length - 1;
      final chunks = [bytes.sublist(0, cut + 50), bytes.sublist(cut + 50)];

      final events = await parseSse(Stream.fromIterable(chunks)).toList();

      expect(events.map((e) => e.event), ['meta', 'delta', 'done']);
      expect(events[1].json['text'], 'Привет');
    });
  });

  group('AppError', () {
    test('ответ backend → вид ошибки и текст сервера', () {
      final e = AppError.fromResponse(429, {
        'success': false,
        'error': {
          'code': 'RATE_LIMITED',
          'message': 'Слишком много запросов. Подождите 30 сек.',
          'retryAfter': 30,
        },
      });
      expect(e.kind, ErrorKind.rateLimited);
      expect(e.message, contains('30 сек'));
      expect(e.retryAfterSeconds, 30);
    });

    test('коды статуса', () {
      expect(AppError.fromResponse(504, null).kind, ErrorKind.timeout);
      expect(AppError.fromResponse(502, {'error': {'code': 'AI_TIMEOUT'}}).kind,
          ErrorKind.timeout);
      expect(AppError.fromResponse(503, null).kind, ErrorKind.server);
      expect(AppError.fromResponse(400, null).kind, ErrorKind.validation);
      expect(AppError.fromResponse(404, null).kind, ErrorKind.notFound);
      expect(AppError.fromResponse(500, 'html-страница').message,
          isNot(contains('html')));
    });

    test('ошибки Dio и таймауты', () {
      final options = RequestOptions(path: '/api/chat');
      expect(
          AppError.from(DioException.connectionTimeout(
                  requestOptions: options, timeout: Duration.zero))
              .kind,
          ErrorKind.timeout);
      expect(
          AppError.from(DioException.connectionError(
                  requestOptions: options, reason: 'refused'))
              .kind,
          ErrorKind.unreachable);
      expect(AppError.from(TimeoutException('idle')).kind, ErrorKind.timeout);
      expect(AppError.from(StateError('x')).kind, ErrorKind.unknown);
      expect(const AppError(ErrorKind.validation, 'x').isRetryable, isFalse);
    });
  });
}
