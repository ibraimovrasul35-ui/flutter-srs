import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app_error.dart';
import '../../core/connectivity_service.dart';
import '../../data/chat_api.dart';
import '../../data/models.dart';
import '../chat/chat_cubit.dart';
import '../widgets/chat_input.dart';
import '../widgets/message_bubble.dart';
import '../widgets/state_views.dart';
import '../widgets/typing_indicator.dart';
import 'history_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  /// [conversationId] == null — новый чат.
  static Route<void> route({String? conversationId}) => MaterialPageRoute(
        builder: (context) => BlocProvider(
          create: (_) => ChatCubit(
            api: context.read<ChatApi>(),
            connectivity: context.read<ConnectivityService>(),
            conversationId: conversationId,
          )..init(),
          child: const ChatScreen(),
        ),
      );

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _picker = ImagePicker();

  static const _suggestions = [
    'Что такое Flutter и чем он хорош?',
    'Составь план подготовки к экзамену за неделю',
    'Переведи на английский: «Рад знакомству»',
    'Объясни, что такое REST API',
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() => context.read<ChatCubit>().send(_controller.text);

  Future<void> _pickImage() async {
    final cubit = context.read<ChatCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Выбрать из галереи'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Сделать фото'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      // Сжимаем на устройстве: меньше трафика и дешевле запрос к AI.
      final file = await _picker.pickImage(
          source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 80);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 4 * 1024 * 1024) {
        messenger.showSnackBar(const SnackBar(
            content: Text('Изображение слишком большое (максимум 4 МБ)')));
        return;
      }
      final name = file.name.toLowerCase();
      final mime = file.mimeType ??
          (name.endsWith('.png')
              ? 'image/png'
              : name.endsWith('.webp')
                  ? 'image/webp'
                  : 'image/jpeg');
      cubit.attachImage(ImageAttachment(bytes, mime));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Не удалось открыть изображение. Проверьте доступ к '
              'камере и галерее')));
    }
  }

  Future<void> _pickRole(ChatState state) async {
    final cubit = context.read<ChatCubit>();
    final roleId = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('Роль помощника',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            for (final role in AiRole.all)
              ListTile(
                leading: Icon(role.icon),
                title: Text(role.title),
                subtitle: Text(role.description),
                trailing:
                    role.id == state.roleId ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, role.id),
              ),
          ],
        ),
      ),
    );
    if (roleId != null) cubit.setRole(roleId);
  }

  void _openHistory() => Navigator.push(context, HistoryScreen.route());

  void _newChat() => Navigator.pushAndRemoveUntil(
      context, ChatScreen.route(), (route) => route.isFirst);

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ChatCubit, ChatState>(
      listenWhen: (a, b) => a.sentCount != b.sentCount,
      listener: (context, state) {
        // Успешная отправка — очищаем поле (если в нём тот же текст).
        if (_controller.text.trim() == state.lastSentText) _controller.clear();
      },
      builder: (context, state) {
        final cubit = context.read<ChatCubit>();
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: InkWell(
              onTap: () => _pickRole(state),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(state.title ?? 'Новый чат',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    Row(children: [
                      Icon(state.role.icon, size: 14),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(state.role.title,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 18),
                    ]),
                  ],
                ),
              ),
            ),
            actions: [
              IconButton(
                tooltip: 'История диалогов',
                icon: const Icon(Icons.history),
                onPressed: _openHistory,
              ),
              PopupMenuButton<String>(
                onSelected: (value) => switch (value) {
                  'new' => _newChat(),
                  'stream' => cubit.toggleStreaming(),
                  _ => null,
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'new',
                    child: ListTile(
                        leading: Icon(Icons.add_comment_outlined),
                        title: Text('Новый чат')),
                  ),
                  CheckedPopupMenuItem(
                    value: 'stream',
                    checked: state.streaming,
                    child: const Text('Потоковый ответ'),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              if (state.isOffline) const OfflineBanner(),
              Expanded(child: _buildContent(context, state)),
              if (state.error != null) _ErrorBar(state: state),
              ChatInput(
                controller: _controller,
                isSending: state.isSending,
                attachment: state.attachment,
                onSend: _send,
                onAttach: _pickImage,
                onRemoveAttachment: cubit.removeImage,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context, ChatState state) {
    final cubit = context.read<ChatCubit>();
    switch (state.status) {
      case ChatStatus.loading:
        return const LoadingView(text: 'Загружаем диалог…');
      case ChatStatus.loadFailure:
        return ErrorView(error: state.loadError!, onRetry: cubit.load);
      case ChatStatus.ready:
        break;
    }

    if (state.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 24),
          EmptyView(
            icon: state.role.icon,
            title: 'Чем могу помочь?',
            subtitle: '${state.role.title}: ${state.role.description.toLowerCase()}.\n'
                'Можно прикрепить фото и спросить о нём.',
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _suggestions)
                ActionChip(
                  label: Text(s),
                  onPressed: state.isSending
                      ? null
                      : () {
                          _controller.text = s;
                          _send();
                        },
                ),
            ],
          ),
        ],
      );
    }

    // reverse: новые сообщения внизу, история прокручивается вверх.
    final messages = state.messages.reversed.toList();
    final extra = state.isTyping ? 1 : 0;
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: messages.length + extra,
      itemBuilder: (context, index) {
        if (state.isTyping && index == 0) return const TypingIndicator();
        final message = messages[index - extra];
        return MessageBubble(
          key: ValueKey(message.id),
          message: message,
          onRetry: identical(message, state.failedMessage) &&
                  !state.isSending &&
                  (state.error?.isRetryable ?? true)
              ? cubit.retry
              : null,
        );
      },
    );
  }
}

/// Ошибка последней отправки: Offline / Timeout / Error с «Повторить».
class _ErrorBar extends StatelessWidget {
  final ChatState state;

  const _ErrorBar({required this.state});

  @override
  Widget build(BuildContext context) {
    final error = state.error!;
    final scheme = Theme.of(context).colorScheme;
    final cubit = context.read<ChatCubit>();
    final canRetry = state.failedMessage != null && error.isRetryable;
    final title = switch (error.kind) {
      ErrorKind.offline => 'Нет сети',
      ErrorKind.timeout => 'Превышено время ожидания',
      ErrorKind.rateLimited => 'Слишком часто',
      _ => 'Ошибка',
    };

    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        child: Row(
          children: [
            Icon(iconForError(error.kind), color: scheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: scheme.onErrorContainer)),
                  Text(error.message,
                      style: TextStyle(
                          fontSize: 13, color: scheme.onErrorContainer)),
                ],
              ),
            ),
            if (canRetry)
              TextButton(
                  onPressed: state.isSending ? null : cubit.retry,
                  child: const Text('Повторить')),
            IconButton(
              tooltip: 'Скрыть',
              onPressed: cubit.dismissError,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
