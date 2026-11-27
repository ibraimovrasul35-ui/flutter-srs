import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/app_error.dart';
import '../core/config.dart';
import '../core/sse.dart';
import 'models.dart';

/// Запрос к AI: текст, роль, диалог и (необязательно) картинка.
class ChatRequest {
  final String message;
  final String? conversationId;
  final String role;
  final ImageAttachment? image;

  const ChatRequest({
    required this.message,
    required this.role,
    this.conversationId,
    this.image,
  });

  Map<String, dynamic> toJson() => {
        'message': message,
        'conversationId': ?conversationId,
        'role': role,
        if (image != null)
          'image': {
            'mimeType': image!.mimeType,
            'data': base64Encode(image!.bytes),
          },
      };
}

/// Всё общение с backend. Ошибки всегда приходят как [AppError].
abstract interface class ChatApi {
  Future<ChatReply> sendMessage(ChatRequest request, {CancelToken? cancel});

  /// Ответ по частям (Server-Sent Events).
  Stream<ChatStreamEvent> streamMessage(ChatRequest request,
      {CancelToken? cancel});

  Future<List<Conversation>> listConversations();

  Future<(Conversation, List<ChatMessage>)> getConversation(String id);

  Future<void> deleteConversation(String id);
}

class DioChatApi implements ChatApi {
  final Dio _dio;

  DioChatApi(this._dio);

  /// Единый Dio: адрес сервера, таймауты и заголовок X-Client-Id.
  static Dio createDio({required String clientId, String? baseUrl}) {
    return Dio(BaseOptions(
      baseUrl: baseUrl ?? AppConfig.apiBaseUrl,
      connectTimeout: AppConfig.connectTimeout,
      receiveTimeout: AppConfig.receiveTimeout,
      sendTimeout: const Duration(seconds: 30),
      contentType: Headers.jsonContentType,
      headers: {'X-Client-Id': clientId},
    ));
  }

  Future<T> _guard<T>(Future<T> Function() request) async {
    try {
      return await request();
    } catch (e) {
      throw AppError.from(e);
    }
  }

  @override
  Future<ChatReply> sendMessage(ChatRequest request, {CancelToken? cancel}) {
    return _guard(() async {
      final response = await _dio.post<Map<String, dynamic>>('/api/chat',
          data: request.toJson(), cancelToken: cancel);
      return ChatReply.fromJson(response.data!);
    });
  }

  @override
  Stream<ChatStreamEvent> streamMessage(ChatRequest request,
      {CancelToken? cancel}) async* {
    final Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        '/api/chat/stream',
        data: request.toJson(),
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: AppConfig.streamIdleTimeout,
          headers: {'Accept': 'text/event-stream'},
          // Ошибку (400/404/429…) сервер присылает обычным JSON — читаем сами.
          validateStatus: (_) => true,
        ),
      );
    } catch (e) {
      throw AppError.from(e);
    }

    final body = response.data!;
    final status = response.statusCode ?? 0;
    if (status != 200) {
      throw AppError.fromResponse(status, await _readJson(body.stream));
    }

    try {
      // Таймаут считается по байтам: ping сервера (каждые 15 с) его сбрасывает,
      // поэтому долгое «обдумывание» AI не считается обрывом.
      final events =
          parseSse(body.stream.timeout(AppConfig.streamIdleTimeout));
      await for (final e in events) {
        switch (e.event) {
          case 'meta':
            yield StreamStarted(e.json['conversationId'] as String);
          case 'delta':
            yield StreamDelta(e.json['text'] as String);
          case 'done':
            yield StreamDone(ChatReply.fromJson(e.json));
            return;
          case 'error':
            final json = e.json;
            throw AppError.fromResponse(
                (json['status'] as num?)?.toInt() ?? 500, {'error': json});
        }
      }
      // Поток оборвался без `done`.
      throw AppError.unreachable;
    } on AppError {
      rethrow;
    } catch (e) {
      throw AppError.from(e);
    }
  }

  static Future<Object?> _readJson(Stream<List<int>> stream) async {
    try {
      final text = await utf8.decodeStream(stream);
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<Conversation>> listConversations() {
    return _guard(() async {
      final response =
          await _dio.get<Map<String, dynamic>>('/api/conversations');
      return (response.data!['conversations'] as List)
          .map((c) => Conversation.fromJson(c as Map<String, dynamic>))
          .toList();
    });
  }

  @override
  Future<(Conversation, List<ChatMessage>)> getConversation(String id) {
    return _guard(() async {
      final response =
          await _dio.get<Map<String, dynamic>>('/api/conversations/$id');
      final data = response.data!;
      return (
        Conversation.fromJson(data['conversation'] as Map<String, dynamic>),
        (data['messages'] as List)
            .map((m) => ChatMessage.fromJson(m as Map<String, dynamic>))
            .toList(),
      );
    });
  }

  @override
  Future<void> deleteConversation(String id) {
    return _guard(() => _dio.delete<void>('/api/conversations/$id'));
  }
}
