import 'dart:async';
import 'dart:convert';

/// Одно событие Server-Sent Events: `event: delta` + `data: {...}`.
class SseEvent {
  final String event;
  final String data;

  const SseEvent(this.event, this.data);

  Map<String, dynamic> get json => jsonDecode(data) as Map<String, dynamic>;

  @override
  String toString() => 'SseEvent($event, $data)';
}

/// Превращает поток байтов ответа в поток событий SSE.
/// Строки-комментарии (`: ping`) пропускаются, событие заканчивается
/// пустой строкой. Части UTF-8 символов между чанками склеиваются верно.
Stream<SseEvent> parseSse(Stream<List<int>> bytes) async* {
  var event = 'message';
  final data = <String>[];

  await for (final line
      in const LineSplitter().bind(utf8.decoder.bind(bytes))) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield SseEvent(event, data.join('\n'));
      event = 'message';
      data.clear();
    } else if (line.startsWith(':')) {
      continue; // комментарий / ping
    } else if (line.startsWith('event:')) {
      event = line.substring(6).trim();
    } else if (line.startsWith('data:')) {
      data.add(line.substring(5).trimLeft());
    }
  }
  if (data.isNotEmpty) yield SseEvent(event, data.join('\n'));
}
