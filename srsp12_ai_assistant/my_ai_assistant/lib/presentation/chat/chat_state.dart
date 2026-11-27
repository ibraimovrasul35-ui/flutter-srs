part of 'chat_cubit.dart';

/// Загрузка открытого диалога: Loading / готов / ошибка.
enum ChatStatus { loading, ready, loadFailure }

const _unset = Object();

final class ChatState extends Equatable {
  final ChatStatus status;
  final String? conversationId;
  final String? title;
  final String roleId;
  final List<ChatMessage> messages; // по времени, новые в конце

  /// Запрос к AI в процессе: повторно отправить нельзя.
  final bool isSending;

  /// «AI печатает…» — ждём первые слова ответа.
  final bool isTyping;

  /// Ошибка последней отправки (Error / Offline / Timeout).
  final AppError? error;
  final AppError? loadError;
  final bool isOffline;
  final bool streaming;

  /// Картинка, прикреплённая к следующему сообщению.
  final ImageAttachment? attachment;

  /// Растёт после каждой успешной отправки — сигнал UI очистить поле ввода.
  final int sentCount;
  final String? lastSentText;

  const ChatState({
    this.status = ChatStatus.ready,
    this.conversationId,
    this.title,
    this.roleId = 'assistant',
    this.messages = const [],
    this.isSending = false,
    this.isTyping = false,
    this.error,
    this.loadError,
    this.isOffline = false,
    this.streaming = true,
    this.attachment,
    this.sentCount = 0,
    this.lastSentText,
  });

  /// Empty: новый диалог без сообщений.
  bool get isEmpty => status == ChatStatus.ready && messages.isEmpty;

  AiRole get role => AiRole.byId(roleId);

  ChatMessage? get failedMessage {
    final last = messages.isEmpty ? null : messages.last;
    return last != null && last.isUser && last.status == MessageStatus.failed
        ? last
        : null;
  }

  ChatState copyWith({
    ChatStatus? status,
    String? conversationId,
    String? title,
    String? roleId,
    List<ChatMessage>? messages,
    bool? isSending,
    bool? isTyping,
    Object? error = _unset,
    Object? loadError = _unset,
    bool? isOffline,
    bool? streaming,
    Object? attachment = _unset,
    int? sentCount,
    String? lastSentText,
  }) {
    return ChatState(
      status: status ?? this.status,
      conversationId: conversationId ?? this.conversationId,
      title: title ?? this.title,
      roleId: roleId ?? this.roleId,
      messages: messages ?? this.messages,
      isSending: isSending ?? this.isSending,
      isTyping: isTyping ?? this.isTyping,
      error: identical(error, _unset) ? this.error : error as AppError?,
      loadError: identical(loadError, _unset)
          ? this.loadError
          : loadError as AppError?,
      isOffline: isOffline ?? this.isOffline,
      streaming: streaming ?? this.streaming,
      attachment: identical(attachment, _unset)
          ? this.attachment
          : attachment as ImageAttachment?,
      sentCount: sentCount ?? this.sentCount,
      lastSentText: lastSentText ?? this.lastSentText,
    );
  }

  @override
  List<Object?> get props => [
        status,
        conversationId,
        title,
        roleId,
        messages,
        isSending,
        isTyping,
        error,
        loadError,
        isOffline,
        streaming,
        attachment,
        sentCount,
        lastSentText,
      ];
}
