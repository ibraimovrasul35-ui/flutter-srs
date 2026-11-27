import 'package:flutter/material.dart';

import '../../core/config.dart';
import '../../data/models.dart';

/// Поле ввода, кнопка прикрепления фото и кнопка отправки.
/// Пока идёт запрос, отправить ещё раз нельзя (кнопка показывает прогресс).
class ChatInput extends StatelessWidget {
  final TextEditingController controller;
  final bool isSending;
  final ImageAttachment? attachment;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final VoidCallback onRemoveAttachment;

  const ChatInput({
    super.key,
    required this.controller,
    required this.isSending,
    required this.attachment,
    required this.onSend,
    required this.onAttach,
    required this.onRemoveAttachment,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (attachment != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 8),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(attachment!.bytes,
                            width: 72, height: 72, fit: BoxFit.cover),
                      ),
                      Positioned(
                        top: -8,
                        right: -8,
                        child: IconButton.filledTonal(
                          visualDensity: VisualDensity.compact,
                          iconSize: 16,
                          tooltip: 'Убрать изображение',
                          onPressed: isSending ? null : onRemoveAttachment,
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ],
                  ),
                ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) {
                  final canSend = !isSending &&
                      (value.text.trim().isNotEmpty || attachment != null);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: 'Прикрепить фото',
                        onPressed: isSending ? null : onAttach,
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                      ),
                      Expanded(
                        child: TextField(
                          controller: controller,
                          enabled: !isSending,
                          minLines: 1,
                          maxLines: 6,
                          maxLength: AppConfig.maxMessageLength,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: attachment != null
                                ? 'Спросите о фото…'
                                : 'Сообщение…',
                            counterText: '',
                            filled: true,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onSubmitted: canSend ? (_) => onSend() : null,
                        ),
                      ),
                      const SizedBox(width: 4),
                      isSending
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 24,
                                height: 24,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2.5),
                              ),
                            )
                          : IconButton.filled(
                              tooltip: 'Отправить',
                              onPressed: canSend ? onSend : null,
                              icon: const Icon(Icons.arrow_upward),
                            ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
