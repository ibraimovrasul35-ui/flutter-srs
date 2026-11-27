import 'package:connectivity_plus/connectivity_plus.dart';

/// Есть ли у устройства сеть. Интерфейс нужен, чтобы подменять его в тестах.
abstract interface class ConnectivityService {
  Future<bool> isOnline();

  Stream<bool> get onlineChanges;
}

class PlusConnectivityService implements ConnectivityService {
  final Connectivity _connectivity;

  PlusConnectivityService([Connectivity? connectivity])
      : _connectivity = connectivity ?? Connectivity();

  static bool _online(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  @override
  Future<bool> isOnline() async {
    try {
      return _online(await _connectivity.checkConnectivity());
    } catch (_) {
      return true; // не смогли проверить — пусть решит сам запрос
    }
  }

  @override
  Stream<bool> get onlineChanges =>
      _connectivity.onConnectivityChanged.map(_online).distinct();
}
