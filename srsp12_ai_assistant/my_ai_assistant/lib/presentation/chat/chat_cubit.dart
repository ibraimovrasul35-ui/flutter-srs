import 'dart:async';

import 'package:dio/dio.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_error.dart';
import '../../core/config.dart';
import '../../core/connectivity_service.dart';
import '../../data/chat_api.dart';
import '../../data/models.dart';

part 'chat_state.dart';

class ChatCubit extends Cubit<ChatState> {
  final ChatApi _api;
  final ConnectivityService _connectivity;

  ChatCubit({
    required this._api,
    required this._connectivity,
    String? conversationId,
    String roleId = 'assistant',
  }) : super(ChatState(
          conversationId: conversationId,
          roleId: roleId,
          status: conversationId == null ? ChatStatus.ready : ChatStatus.loading,
        ));

  StreamSubscription<bool>? _onlineSub;
  CancelToken? _cancel;

  Future<void> init() async {
    _onlineSub = _connectivity.onlineChanges.listen((online) {
      if (isClosed) return;
      emit(state.copyWith(
        isOffline: !online,
        // Сеть вернулась — убираем устаревшую ошибку «нет интернета».
        error: online && state.error?.kind == ErrorKind.offline
            ? null
            : state.error,
      ));
    });
    final online = await _connectivity.isOnline();
    if (!isClosed) emit(state.copyWith(isOffline: !online));
    if (state.conversationId != null) await load();
  }

  /// Открыть диалог из истории.
  Future<void> load() async {
    final id = state.conversationId;
    if (id == null) return;
    emit(state.copyWith(status: ChatStatus.loading, loadError: null));
    try {
      final (conversation, messages) = await _api.getConversation(id);
      if (isClosed) return;
      emit(state.copyWith(
        status: ChatStatus.ready,
        title: conversation.title,
        roleId: conversation.role,
        messages: messages,
      ));
    } catch (e) {
      if (isClosed) return;
      emit(state.copyWith(
          status: ChatStatus.loadFailure, loadError: await _refine(e)));
    }
  }

  void setRole(String roleId) => emit(state.copyWith(roleId: roleId));

  void toggleStreaming() => emit(state.copyWith(streaming: !state.streaming));

  void attachImage(ImageAttachment image) =>
      emit(state.copyWith(attachment: image, error: null));

  void removeImage() => emit(state.copyWith(attachment: null));

  void dismissError() => emit(state.copyWith(error: null));

  /// Отправка из поля ввода.
  Future<void> send(String text) =>
      _send(text.trim(), state.attachment, fromInput: true);

  /// «Повторить» у неотправленного сообщения.
  Future<void> retry() async {
    final failed = state.failedMessage;
    if (failed == null) return;
    await _send(failed.text, failed.image, fromInput: false);
  }

  Future<void> _send(String text, ImageAttachment? image,
      {required bool fromInput}) async {
    if (state.isSending) return; // защита от повторной отправки
    if (text.isEmpty && image == null) return;
    if (text.length > AppConfig.maxMessageLength) {
      emit(state.copyWith(
          error: const AppError(ErrorKind.validation,
              'Сообщение слишком длинное (максимум ${AppConfig.maxMessageLength} символов)')));
      return;
    }
    if (!await _connectivity.isOnline()) {
      // Запрос не отправляем; текст остаётся в поле ввода.
      emit(state.copyWith(isOffline: true, error: AppError.offline));
      return;
    }

    // Неотправленное сообщение заменяется новой попыткой (без дублей).
    final history = [...state.messages];
    if (state.failedMessage != null) history.removeLast();

    final userMessage = ChatMessage(
      id: 'local_${const Uuid().v4()}',
      author: MessageAuthor.user,
      text: text,
      createdAt: DateTime.now(),
      status: MessageStatus.pending,
      image: image,
      hasImage: image != null,
    );
    emit(state.copyWith(
      messages: [...history, userMessage],
      isSending: true,
      isTyping: true,
      error: null,
    ));

    final request = ChatRequest(
      message: text,
      role: state.roleId,
      conversationId: state.conversationId,
      image: image,
    );
    final cancel = _cancel = CancelToken();

    try {
      final reply = state.streaming
          ? await _streamReply(request, cancel, history, userMessage)
          : await _api.sendMessage(request, cancel: cancel);
      if (isClosed) return;
      emit(state.copyWith(
        conversationId: reply.conversationId,
        title: reply.title,
        messages: [
          ...history,
          userMessage.copyWith(
              id: reply.userMessage.id,
              createdAt: reply.userMessage.createdAt,
              status: MessageStatus.sent),
          reply.message,
        ],
        isSending: false,
        isTyping: false,
        attachment: state.attachment == image ? null : state.attachment,
        sentCount: state.sentCount + 1,
        lastSentText: text,
      ));
    } catch (e) {
      if (isClosed) return;
      // Частичный ответ убираем: сервер его не сохранил.
      emit(state.copyWith(
        messages: [
          ...history,
          userMessage.copyWith(status: MessageStatus.failed),
        ],
        isSending: false,
        isTyping: false,
        error: await _refine(e),
      ));
    }
  }

  /// Streaming: ответ AI дописывается в пузырь по мере генерации.
  Future<ChatReply> _streamReply(ChatRequest request, CancelToken cancel,
      List<ChatMessage> history, ChatMessage userMessage) async {
    var text = '';
    final started = DateTime.now();
    await for (final event in _api.streamMessage(request, cancel: cancel)) {
      if (isClosed) break;
      switch (event) {
        case StreamStarted(:final conversationId):
          emit(state.copyWith(conversationId: conversationId));
        case StreamDelta(text: final delta):
          text += delta;
          emit(state.copyWith(
            isTyping: false,
            messages: [
              ...history,
              userMessage,
              ChatMessage(
                id: 'streaming',
                author: MessageAuthor.assistant,
                text: text,
                createdAt: started,
                status: MessageStatus.pending,
              ),
            ],
          ));
        case StreamDone(:final reply):
          return reply;
      }
    }
    throw AppError.unreachable;
  }

  /// «Сервер недоступен» при выключенном интернете → Offline.
  Future<AppError> _refine(Object error) async {
    final appError = AppError.from(error);
    if (appError.kind == ErrorKind.unreachable &&
        !await _connectivity.isOnline()) {
      return AppError.offline;
    }
    return appError;
  }

  @override
  Future<void> close() {
    _cancel?.cancel();
    _onlineSub?.cancel();
    return super.close();
  }
}
