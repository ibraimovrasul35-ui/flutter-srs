import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';

/// Роли AI (доп. функция). Тексты System Prompt хранятся на сервере,
/// приложение передаёт только id роли.
class AiRole {
  final String id;
  final String title;
  final String description;
  final IconData icon;

  const AiRole(this.id, this.title, this.description, this.icon);

  static const all = [
    AiRole('assistant', 'Универсальный помощник', 'Отвечает на любые вопросы',
        Icons.auto_awesome),
    AiRole('teacher', 'Преподаватель', 'Объясняет просто, с примерами',
        Icons.school_outlined),
    AiRole('programmer', 'Программист', 'Код, отладка, архитектура',
        Icons.code),
    AiRole('translator', 'Переводчик', 'Перевод между языками',
        Icons.translate),
    AiRole('consultant', 'Консультант', 'Советы, планы, решения',
        Icons.lightbulb_outline),
  ];

  static AiRole byId(String? id) =>
      all.firstWhere((r) => r.id == id, orElse: () => all.first);
}

enum MessageAuthor { user, assistant }

enum MessageStatus {
  /// Отправляется (вопрос) или генерируется (ответ при streaming).
  pending,
  sent,

  /// Не отправлено — можно повторить.
  failed,
}

/// Картинка, прикреплённая к вопросу (анализ изображений).
class ImageAttachment extends Equatable {
  final Uint8List bytes;
  final String mimeType;

  const ImageAttachment(this.bytes, this.mimeType);

  @override
  List<Object?> get props => [bytes.length, mimeType, bytes.hashCode];
}

class ChatMessage extends Equatable {
  final String id;
  final MessageAuthor author;
  final String text;
  final DateTime createdAt;
  final MessageStatus status;

  /// Локальная картинка (только что отправленная) — показывается в пузыре.
  final ImageAttachment? image;

  /// Сообщение из истории было с картинкой (сама картинка не хранится).
  final bool hasImage;

  const ChatMessage({
    required this.id,
    required this.author,
    required this.text,
    required this.createdAt,
    this.status = MessageStatus.sent,
    this.image,
    this.hasImage = false,
  });

  bool get isUser => author == MessageAuthor.user;

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String,
        author: json['role'] == 'user'
            ? MessageAuthor.user
            : MessageAuthor.assistant,
        text: (json['content'] as String?) ?? '',
        createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
        hasImage: json['hasImage'] == true,
      );

  ChatMessage copyWith({
    String? id,
    String? text,
    DateTime? createdAt,
    MessageStatus? status,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      author: author,
      text: text ?? this.text,
      createdAt: createdAt ?? this.createdAt,
      status: status ?? this.status,
      image: image,
      hasImage: hasImage,
    );
  }

  @override
  List<Object?> get props =>
      [id, author, text, createdAt, status, image, hasImage];
}

class Conversation extends Equatable {
  final String id;
  final String title;
  final String role;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int messageCount;

  const Conversation({
    required this.id,
    required this.title,
    required this.role,
    required this.createdAt,
    required this.updatedAt,
    required this.messageCount,
  });

  factory Conversation.fromJson(Map<String, dynamic> json) => Conversation(
        id: json['id'] as String,
        title: (json['title'] as String?) ?? 'Диалог',
        role: (json['role'] as String?) ?? 'assistant',
        createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
        updatedAt: DateTime.parse(json['updatedAt'] as String).toLocal(),
        messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
      );

  @override
  List<Object?> get props => [id, title, role, createdAt, updatedAt, messageCount];
}

/// Успешный ответ POST /api/chat (или событие `done` при streaming).
class ChatReply extends Equatable {
  final String conversationId;
  final String title;
  final String role;
  final ChatMessage userMessage;
  final ChatMessage message;

  const ChatReply({
    required this.conversationId,
    required this.title,
    required this.role,
    required this.userMessage,
    required this.message,
  });

  factory ChatReply.fromJson(Map<String, dynamic> json) => ChatReply(
        conversationId: json['conversationId'] as String,
        title: (json['title'] as String?) ?? '',
        role: (json['role'] as String?) ?? 'assistant',
        userMessage:
            ChatMessage.fromJson(json['userMessage'] as Map<String, dynamic>),
        message: ChatMessage.fromJson(json['message'] as Map<String, dynamic>),
      );

  @override
  List<Object?> get props => [conversationId, title, role, userMessage, message];
}

/// События потокового ответа.
sealed class ChatStreamEvent {
  const ChatStreamEvent();
}

final class StreamStarted extends ChatStreamEvent {
  final String conversationId;

  const StreamStarted(this.conversationId);
}

final class StreamDelta extends ChatStreamEvent {
  final String text;

  const StreamDelta(this.text);
}

final class StreamDone extends ChatStreamEvent {
  final ChatReply reply;

  const StreamDone(this.reply);
}
