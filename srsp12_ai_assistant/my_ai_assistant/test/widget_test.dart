import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_ai_assistant/app.dart';
import 'package:my_ai_assistant/core/app_error.dart';
import 'package:my_ai_assistant/data/models.dart';

import 'fakes.dart';

void main() {
  late FakeChatApi api;
  late FakeConnectivity connectivity;

  setUpAll(() => initializeDateFormatting('ru'));
  setUp(() {
    api = FakeChatApi();
    connectivity = FakeConnectivity();
  });

  Widget app() => MyAiAssistantApp(api: api, connectivity: connectivity);

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  // Экран телефона 360×800.
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  testWidgets('Welcome → «Начать общение» → чат → ответ AI', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    expect(find.text('Мой AI-помощник'), findsOneWidget);

    await tapVisible(tester, find.text('Начать общение'));
    await tester.pumpAndSettle();
    expect(find.text('Чем могу помочь?'), findsOneWidget); // Empty

    await tester.enterText(find.byType(TextField), 'Что такое Flutter?');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();

    expect(find.text('Что такое Flutter?'), findsWidgets);
    expect(find.textContaining('UI-фреймворк', findRichText: true), findsOneWidget);
    // Поле ввода очищено после успешной отправки.
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
  });

  testWidgets('ошибка: текст остаётся в поле, «Повторить» отправляет снова',
      (tester) async {
    api.nextError = const AppError(ErrorKind.server, 'Сервер временно не может ответить');
    phone(tester);
    await tester.pumpWidget(app());
    await tapVisible(tester, find.text('Начать общение'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Мой вопрос');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();

    expect(find.text('Сервер временно не может ответить'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Мой вопрос');

    api.nextError = null;
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();

    expect(find.textContaining('UI-фреймворк', findRichText: true), findsOneWidget);
    expect(find.text('Сервер временно не может ответить'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
  });

  testWidgets('История: Empty, затем список с датой, удаление', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tapVisible(tester, find.text('История диалогов'));
    await tester.pumpAndSettle();
    expect(find.text('Диалогов пока нет'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    api.conversations = [
      Conversation(
        id: 'conv_1',
        title: 'Про Flutter',
        role: 'programmer',
        createdAt: DateTime(2026, 11, 18, 14, 5),
        updatedAt: DateTime(2026, 11, 18, 14, 6),
        messageCount: 4,
      ),
    ];
    await tapVisible(tester, find.text('История диалогов'));
    await tester.pumpAndSettle();
    expect(find.text('Про Flutter'), findsOneWidget);
    expect(find.textContaining('18 ноября 2026, 14:05'), findsOneWidget);

    await tester.tap(find.byTooltip('Удалить'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
    await tester.pumpAndSettle();

    expect(find.text('Про Flutter'), findsNothing);
    expect(api.conversations, isEmpty);
    expect(find.text('Диалогов пока нет'), findsOneWidget);
  });
}
