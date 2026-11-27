import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/app_error.dart';
import '../../core/connectivity_service.dart';
import '../../data/chat_api.dart';
import '../../data/models.dart';

enum HistoryStatus { loading, success, empty, failure }

final class HistoryState extends Equatable {
  final HistoryStatus status;
  final List<Conversation> conversations;
  final AppError? error;

  const HistoryState({
    this.status = HistoryStatus.loading,
    this.conversations = const [],
    this.error,
  });

  @override
  List<Object?> get props => [status, conversations, error];
}

class HistoryCubit extends Cubit<HistoryState> {
  final ChatApi _api;
  final ConnectivityService _connectivity;

  HistoryCubit({required this._api, required this._connectivity})
      : super(const HistoryState());

  bool _loading = false;

  Future<void> load({bool silent = false}) async {
    if (_loading) return; // повторный pull-to-refresh во время загрузки
    _loading = true;
    if (!silent) emit(HistoryState(conversations: state.conversations));
    try {
      final list = await _api.listConversations();
      if (isClosed) return;
      emit(HistoryState(
        status: list.isEmpty ? HistoryStatus.empty : HistoryStatus.success,
        conversations: list,
      ));
    } catch (e) {
      if (isClosed) return;
      var error = AppError.from(e);
      if (error.kind == ErrorKind.unreachable &&
          !await _connectivity.isOnline()) {
        error = AppError.offline;
      }
      emit(HistoryState(
          status: HistoryStatus.failure,
          conversations: state.conversations,
          error: error));
    } finally {
      _loading = false;
    }
  }

  /// Удаляет сразу из списка; при ошибке возвращает диалог на место.
  Future<AppError?> delete(String id) async {
    final before = state.conversations;
    final after = before.where((c) => c.id != id).toList();
    emit(HistoryState(
      status: after.isEmpty ? HistoryStatus.empty : HistoryStatus.success,
      conversations: after,
    ));
    try {
      await _api.deleteConversation(id);
      return null;
    } catch (e) {
      final error = AppError.from(e);
      if (error.kind == ErrorKind.notFound) return null; // уже удалён
      if (!isClosed) {
        emit(HistoryState(status: HistoryStatus.success, conversations: before));
      }
      return error;
    }
  }
}
