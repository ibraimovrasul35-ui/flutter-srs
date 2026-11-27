/// Настройки приложения. Адрес backend можно поменять без правки кода:
/// `flutter run --dart-define=API_BASE_URL=http://192.168.1.10:3000`
///
/// 10.0.2.2 — это компьютер, на котором запущен Android-эмулятор.
/// В приложении нет ключа AI: все запросы к Gemini идут через backend.
class AppConfig {
  const AppConfig._();

  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:3000',
  );

  static const connectTimeout = Duration(seconds: 10);

  /// Обычный ответ: модель может думать долго.
  static const receiveTimeout = Duration(seconds: 90);

  /// Streaming: максимальная пауза между частями ответа
  /// (сервер шлёт ping каждые 15 с).
  static const streamIdleTimeout = Duration(seconds: 45);

  static const maxMessageLength = 4000;
}
