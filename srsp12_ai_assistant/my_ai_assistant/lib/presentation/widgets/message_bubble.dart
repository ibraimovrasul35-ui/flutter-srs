import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:intl/intl.dart';

import '../../data/models.dart';

/// Пузырь сообщения: текст (у AI — Markdown), картинка, время и статус.
class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final VoidCallback? onRetry;

  const MessageBubble({super.key, required this.message, this.onRetry});

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: message.text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
          content: Text('Текст скопирован'), duration: Duration(seconds: 1)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isUser = message.isUser;
    final failed = message.status == MessageStatus.failed;
    final background = isUser
        ? (failed ? scheme.errorContainer : scheme.primaryContainer)
        : scheme.surfaceContainerHigh;
    final foreground = isUser
        ? (failed ? scheme.onErrorContainer : scheme.onPrimaryContainer)
        : scheme.onSurface;

    final bubble = Container(
      constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * (isUser ? 0.78 : 0.86)),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(isUser ? 18 : 4),
          bottomRight: Radius.circular(isUser ? 4 : 18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.image != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(message.image!.bytes,
                    height: 180, fit: BoxFit.cover, gaplessPlayback: true),
              ),
            )
          else if (message.hasImage)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.image_outlined, size: 16, color: foreground),
                const SizedBox(width: 4),
                Text('Изображение',
                    style: TextStyle(color: foreground, fontSize: 13)),
              ]),
            ),
          if (message.text.isNotEmpty)
            isUser
                ? Text(message.text,
                    style: TextStyle(color: foreground, fontSize: 15))
                : MarkdownBody(
                    data: message.text,
                    styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                      p: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
                      code: theme.textTheme.bodyMedium?.copyWith(
                          fontFamily: 'monospace',
                          backgroundColor: scheme.surfaceContainerHighest),
                      codeblockDecoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
          const SizedBox(height: 4),
          _Footer(message: message, color: foreground),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment:
                isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isUser) ...[
                CircleAvatar(
                  radius: 14,
                  backgroundColor: scheme.primary,
                  child: Icon(Icons.auto_awesome,
                      size: 16, color: scheme.onPrimary),
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: GestureDetector(
                  onLongPress:
                      message.text.isEmpty ? null : () => _copy(context),
                  child: bubble,
                ),
              ),
            ],
          ),
          if (failed && onRetry != null)
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Не отправлено · Повторить'),
              style: TextButton.styleFrom(foregroundColor: scheme.error),
            ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final ChatMessage message;
  final Color color;

  const _Footer({required this.message, required this.color});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: color.withValues(alpha: 0.7), fontSize: 11);
    final time = DateFormat.Hm('ru').format(message.createdAt);
    final IconData? icon = switch ((message.isUser, message.status)) {
      (true, MessageStatus.pending) => Icons.schedule,
      (true, MessageStatus.sent) => Icons.done,
      (true, MessageStatus.failed) => Icons.error_outline,
      _ => null,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(time, style: style),
        if (icon != null) ...[
          const SizedBox(width: 4),
          Icon(icon, size: 13, color: style.color),
        ],
      ],
    );
  }
}
