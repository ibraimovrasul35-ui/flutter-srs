import 'dart:async';

import 'package:dio/dio.dart';
import 'package:equatable/equatable.dart';

/// Вид ошибки — от него зависит, что показать пользователю.
enum ErrorKind {
  /// Нет интернета на устройстве.
  offline,

  /// Интернет есть, но сервер недоступен (не запущен, неверный адрес).
  unreachable,

  /// Сервер или AI не ответили вовремя.
  timeout,

  /// Временная ошибка сервера / AI (5xx).
  server,

  /// Превышен лимит запросов (429).
  rateLimited,

  /// Неверные данные (400, 413).
  validation,

  /// Диалог не найден (404).
  notFound,

  unknown,
}

/// Ошибка для UI: только понятный текст, без технических подробностей.
class AppError extends Equatable implements Exception {
  final ErrorKind kind;
  final String message;
  final String? code;
  final int? retryAfterSeconds;

  const AppError(this.kind, this.message, {this.code, this.retryAfterSeconds});

  static const offline =
      AppError(ErrorKind.offline, 'Нет подключения к интернету');
  static const unreachable = AppError(ErrorKind.unreachable,
      'Не удаётся подключиться к серверу. Попробуйте позже');
  static const timeout = AppError(
      ErrorKind.timeout, 'Сервер не ответил вовремя. Попробуйте ещё раз');
  static const unknown =
      AppError(ErrorKind.unknown, 'Что-то пошло не так. Попробуйте ещё раз');

  /// Можно ли повторить тот же запрос без изменений.
  bool get isRetryable =>
      kind != ErrorKind.validation && kind != ErrorKind.notFound;

  static String _defaultMessage(ErrorKind kind) => switch (kind) {
        ErrorKind.offline => offline.message,
        ErrorKind.unreachable => unreachable.message,
        ErrorKind.timeout => timeout.message,
        ErrorKind.server =>
          'Сервер временно не может ответить. Попробуйте позже',
        ErrorKind.rateLimited => 'Слишком много запросов. Подождите немного',
        ErrorKind.validation => 'Проверьте сообщение и попробуйте снова',
        ErrorKind.notFound => 'Диалог не найден — возможно, он удалён',
        ErrorKind.unknown => unknown.message,
      };

  static ErrorKind _kindForStatus(int status, String? code) {
    if (code == 'AI_TIMEOUT' || status == 504) return ErrorKind.timeout;
    if (status == 429) return ErrorKind.rateLimited;
    if (status == 404) return ErrorKind.notFound;
    if (status == 400 || status == 413) return ErrorKind.validation;
    if (status >= 500) return ErrorKind.server;
    return ErrorKind.unknown;
  }

  /// Ответ backend `{ success: false, error: { code, message, retryAfter } }`.
  factory AppError.fromResponse(int status, Object? body) {
    String? code;
    String? message;
    int? retryAfter;
    if (body is Map && body['error'] is Map) {
      final error = body['error'] as Map;
      code = error['code'] as String?;
      message = error['message'] as String?;
      retryAfter = (error['retryAfter'] as num?)?.toInt();
    }
    final kind = _kindForStatus(status, code);
    return AppError(
      kind,
      (message == null || message.isEmpty) ? _defaultMessage(kind) : message,
      code: code,
      retryAfterSeconds: retryAfter,
    );
  }

  /// Любая ошибка запроса → AppError.
  factory AppError.from(Object error) {
    if (error is AppError) return error;
    if (error is TimeoutException) return timeout;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.transformTimeout:
          return timeout;
        case DioExceptionType.connectionError:
          // Есть ли интернет вообще, уточняет ChatCubit через Connectivity.
          return unreachable;
        case DioExceptionType.badResponse:
          final response = error.response;
          return AppError.fromResponse(
              response?.statusCode ?? 0, response?.data);
        case DioExceptionType.cancel:
          return const AppError(ErrorKind.unknown, 'Запрос отменён');
        case DioExceptionType.badCertificate:
        case DioExceptionType.unknown:
          final inner = error.error;
          if (inner is TimeoutException) return timeout;
          if ('$inner'.contains('SocketException')) return unreachable;
          return unknown;
      }
    }
    return unknown;
  }

  @override
  List<Object?> get props => [kind, message, code, retryAfterSeconds];

  @override
  String toString() => 'AppError($kind, $code)';
}
