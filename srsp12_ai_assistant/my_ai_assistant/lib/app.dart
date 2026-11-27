import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'core/connectivity_service.dart';
import 'data/chat_api.dart';
import 'presentation/screens/welcome_screen.dart';

class MyAiAssistantApp extends StatelessWidget {
  final ChatApi api;
  final ConnectivityService connectivity;

  const MyAiAssistantApp({
    super.key,
    required this.api,
    required this.connectivity,
  });

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF6750A4), brightness: brightness),
          useMaterial3: true,
        );

    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<ChatApi>.value(value: api),
        RepositoryProvider<ConnectivityService>.value(value: connectivity),
      ],
      child: MaterialApp(
        title: 'Мой AI-помощник',
        debugShowCheckedModeBanner: false,
        theme: theme(Brightness.light),
        darkTheme: theme(Brightness.dark),
        home: const WelcomeScreen(),
      ),
    );
  }
}
