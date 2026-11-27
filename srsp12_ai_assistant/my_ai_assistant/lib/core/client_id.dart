import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Анонимный id устройства. Создаётся один раз и отправляется в заголовке
/// X-Client-Id: по нему сервер хранит историю диалогов этого устройства.
Future<String> loadClientId(SharedPreferences prefs) async {
  const key = 'client_id';
  final saved = prefs.getString(key);
  if (saved != null) return saved;
  final id = 'dev_${const Uuid().v4().replaceAll('-', '')}';
  await prefs.setString(key, id);
  return id;
}
