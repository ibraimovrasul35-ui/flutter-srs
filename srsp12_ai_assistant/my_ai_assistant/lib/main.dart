import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/client_id.dart';
import 'core/connectivity_service.dart';
import 'data/chat_api.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ru');

  final prefs = await SharedPreferences.getInstance();
  final clientId = await loadClientId(prefs);
  final api = DioChatApi(DioChatApi.createDio(clientId: clientId));

  runApp(MyAiAssistantApp(api: api, connectivity: PlusConnectivityService()));
}
