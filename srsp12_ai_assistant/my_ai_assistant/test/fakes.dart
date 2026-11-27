import 'dart:async';

import 'package:dio/dio.dart';
import 'package:my_ai_assistant/core/connectivity_service.dart';
import 'package:my_ai_assistant/data/chat_api.dart';
import 'package:my_ai_assistant/data/models.dart';

class FakeConnectivity implements ConnectivityService {
  bool online;
  final _controller = StreamController<bool>.broadcast();

  FakeConnectivity({this.online = true});

  void set(bool value) {
    online = value;
    _controller.add(value);
  }

  @override
  Future<bool> isOnline() async => online;

  @override
  Stream<bool> get onlineChanges => _controller.stream;
}

ChatReply makeReply(String question, String answer,
    {String conversationId = 'conv_test'}) {
  final now = DateTime(2026, 11, 20, 10, 30);
  return ChatReply(
    conversationId: conversationId,
    title: question,
    role: 'assistant',
    userMessage: ChatMessage(
        id: 'msg_u', author: MessageAuthor.user, text: question, createdAt: now),
    message: ChatMessage(
        id: 'msg_a',
        author: MessageAuthor.assistant,
        text: answer,
        createdAt: now.add(const Duration(seconds: 2))),
  );
}

/// Фейковый backend для тестов Cubit и виджетов.
class FakeChatApi implements ChatApi {
  final requests = <ChatRequest>[];

  /// Ответ на следующий запрос; null — вернуть [nextError].
  Object? nextError;
  Completer<void>? gate; // задержать ответ, пока тест не разрешит
  String answer = 'Flutter — это UI-фреймворк от Google.';
  List<Conversation> conversations = [];

  @override
  Future<ChatReply> sendMessage(ChatRequest request,
      {CancelToken? cancel}) async {
    requests.add(request);
    await gate?.future;
    if (nextError != null) throw nextError!;
    return makeReply(request.message, answer);
  }

  @override
  Stream<ChatStreamEvent> streamMessage(ChatRequest request,
      {CancelToken? cancel}) async* {
    requests.add(request);
    yield const StreamStarted('conv_test');
    await gate?.future;
    if (nextError != null) throw nextError!;
    for (final word in answer.split(' ')) {
      yield StreamDelta('$word ');
    }
    yield StreamDone(makeReply(request.message, answer));
  }

  @override
  Future<List<Conversation>> listConversations() async => conversations;

  @override
  Future<(Conversation, List<ChatMessage>)> getConversation(String id) async {
    final c = conversations.firstWhere((c) => c.id == id);
    final reply = makeReply('Старый вопрос', 'Старый ответ', conversationId: id);
    return (c, [reply.userMessage, reply.message]);
  }

  @override
  Future<void> deleteConversation(String id) async {
    conversations = conversations.where((c) => c.id != id).toList();
  }
}
