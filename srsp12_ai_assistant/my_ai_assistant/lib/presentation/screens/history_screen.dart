import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../core/connectivity_service.dart';
import '../../data/chat_api.dart';
import '../../data/models.dart';
import '../history/history_cubit.dart';
import '../widgets/state_views.dart';
import 'chat_screen.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
        builder: (context) => BlocProvider(
          create: (_) => HistoryCubit(
            api: context.read<ChatApi>(),
            connectivity: context.read<ConnectivityService>(),
          )..load(),
          child: const HistoryScreen(),
        ),
      );

  /// Открыть чат вместо текущего (под ним остаётся только Welcome).
  static void _openChat(BuildContext context, {String? conversationId}) {
    Navigator.pushAndRemoveUntil(
      context,
      ChatScreen.route(conversationId: conversationId),
      (route) => route.isFirst,
    );
  }

  Future<bool> _confirmDelete(BuildContext context, Conversation c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить диалог?'),
        content: Text('«${c.title}» будет удалён без возможности восстановления.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Удалить')),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _delete(BuildContext context, Conversation c) async {
    final cubit = context.read<HistoryCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final error = await cubit.delete(c.id);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(error == null
            ? 'Диалог удалён'
            : 'Не удалось удалить: ${error.message}'),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<HistoryCubit>();
    return Scaffold(
      appBar: AppBar(title: const Text('История диалогов')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openChat(context),
        icon: const Icon(Icons.add_comment_outlined),
        label: const Text('Новый чат'),
      ),
      body: BlocBuilder<HistoryCubit, HistoryState>(
        builder: (context, state) {
          switch (state.status) {
            case HistoryStatus.loading:
              return const LoadingView(text: 'Загружаем историю…');
            case HistoryStatus.failure:
              return ErrorView(error: state.error!, onRetry: cubit.load);
            case HistoryStatus.empty:
              return RefreshIndicator(
                onRefresh: () => cubit.load(silent: true),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 120),
                    EmptyView(
                      icon: Icons.forum_outlined,
                      title: 'Диалогов пока нет',
                      subtitle: 'Начните новый чат — он появится здесь',
                    ),
                  ],
                ),
              );
            case HistoryStatus.success:
              return RefreshIndicator(
                onRefresh: () => cubit.load(silent: true),
                child: ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: state.conversations.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final c = state.conversations[index];
                    return Dismissible(
                      key: ValueKey(c.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: Theme.of(context).colorScheme.error,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 24),
                        child: Icon(Icons.delete_outline,
                            color: Theme.of(context).colorScheme.onError),
                      ),
                      confirmDismiss: (_) => _confirmDelete(context, c),
                      onDismissed: (_) => _delete(context, c),
                      child: _ConversationTile(
                        conversation: c,
                        onTap: () => _openChat(context, conversationId: c.id),
                        onDelete: () async {
                          if (await _confirmDelete(context, c) &&
                              context.mounted) {
                            await _delete(context, c);
                          }
                        },
                      ),
                    );
                  },
                ),
              );
          }
        },
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final Conversation conversation;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _ConversationTile({
    required this.conversation,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final role = AiRole.byId(conversation.role);
    final created =
        DateFormat('d MMMM yyyy, HH:mm', 'ru').format(conversation.createdAt);
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(child: Icon(role.icon, size: 20)),
      title: Text(conversation.title,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('Создан $created · ${conversation.messageCount} сообщ.\n'
          '${role.title}'),
      isThreeLine: true,
      trailing: IconButton(
        tooltip: 'Удалить',
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
    );
  }
}
