import 'package:flutter/material.dart';

import 'chat_screen.dart';
import 'history_screen.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  // Логотип
                  Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [scheme.primary, scheme.tertiary],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: scheme.primary.withValues(alpha: 0.35),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Icon(Icons.auto_awesome,
                        size: 56, color: scheme.onPrimary),
                  ),
                  const SizedBox(height: 28),
                  Text('Мой AI-помощник',
                      style: theme.textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Text(
                    'Задавайте вопросы, просите объяснить тему, написать код '
                    'или перевести текст. Ответы даёт настоящая модель Google Gemini.',
                    style: theme.textTheme.bodyLarge
                        ?.copyWith(color: scheme.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  const _Feature(
                      icon: Icons.theater_comedy_outlined,
                      text: 'Роли: преподаватель, программист, переводчик, '
                          'консультант'),
                  const _Feature(
                      icon: Icons.bolt_outlined,
                      text: 'Ответ появляется по мере генерации'),
                  const _Feature(
                      icon: Icons.image_search_outlined,
                      text: 'Анализ фото: прикрепите снимок и спросите о нём'),
                  const _Feature(
                      icon: Icons.history,
                      text: 'История диалогов сохраняется'),
                  const SizedBox(height: 32),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16)),
                      onPressed: () =>
                          Navigator.push(context, ChatScreen.route()),
                      icon: const Icon(Icons.chat_bubble_outline),
                      label: const Text('Начать общение',
                          style: TextStyle(fontSize: 16)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () =>
                        Navigator.push(context, HistoryScreen.route()),
                    icon: const Icon(Icons.history),
                    label: const Text('История диалогов'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Feature({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, color: scheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
