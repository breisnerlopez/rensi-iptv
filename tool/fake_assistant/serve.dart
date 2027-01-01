// Servicio de IA simulado para la app de pruebas, sin gastar nada.
//
//   dart tool/fake_assistant/serve.dart [puerto] [deepseek|openai]
//
// En la app QA: `qa_base_asistente` = http://10.0.2.2:<puerto> (con /v1 si se
// imita a OpenAI) y, como clave, la que imprime al arrancar.
//
// Contesta con reglas sencillas sobre la última frase:
//   «pon/ponme/reproduce X»  → busca X y reproduce el primer resultado
//   «tráiler de X»           → busca X y abre su tráiler
//   «qué veo / recomienda»   → recommend
//   «historial / seguir»     → get_library
//   «borra el historial»     → clear_data (la app pide confirmación)
//   otra cosa                → la busca en el catálogo
import 'dart:convert';
import 'dart:io';

import 'fake_assistant.dart';

Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.parse(args[0]) : 9099;
  final dialect = args.length > 1 && args[1] == 'openai'
      ? FakeDialect.openai
      : FakeDialect.deepseek;
  final fake = await FakeAssistant.start(
      dialect: dialect, address: InternetAddress.anyIPv4, port: port);
  fake.responder = _script;
  stdout
    ..writeln('Asistente simulado (${dialect.name}) en el puerto $port')
    ..writeln('Clave: ${fake.apiKey}');
}

String? _firstRef(String content) {
  try {
    final items = (jsonDecode(content) as Map)['items'];
    return items is List && items.isNotEmpty
        ? (items.first as Map)['ref'] as String?
        : null;
  } catch (_) {
    return null;
  }
}

FakeReply _script(FakeRequest r) {
  final last = r.last;
  final question = (r.messages.lastWhere((m) => m['role'] == 'user')['content']
          as String)
      .toLowerCase();
  if (last['role'] == 'tool') {
    final calls = r.messages[r.messages.length - 2]['tool_calls'] as List?;
    final called = calls == null
        ? ''
        : ((calls.last as Map)['function'] as Map)['name'] as String;
    final content = last['content'] as String;
    if (called == 'search_catalog') {
      final ref = _firstRef(content);
      if (ref == null) {
        return const FakeReply.text('No tienes nada así en tu catálogo.');
      }
      if (question.contains('tráiler') || question.contains('trailer')) {
        return FakeReply.tools([
          FakeToolCall('play_trailer', {'ref': ref}),
        ]);
      }
      if (RegExp(r'^(pon|ponme|reproduce|play)\b').hasMatch(question)) {
        return FakeReply.tools([
          FakeToolCall('play', {'ref': ref}),
        ]);
      }
      return const FakeReply.text('Esto es lo que tienes.');
    }
    if (content.contains('"declined"')) {
      return const FakeReply.text('De acuerdo, no toco nada.');
    }
    if (content.contains('"error"')) {
      return const FakeReply.text('No he podido hacerlo.');
    }
    return const FakeReply.text('Hecho.');
  }
  if (question.contains('borra') && question.contains('historial')) {
    return const FakeReply.tools([
      FakeToolCall('clear_data', {'what': 'history'}),
    ]);
  }
  if (question.contains('qué veo') || question.contains('recomi')) {
    return const FakeReply.tools([FakeToolCall('recommend')]);
  }
  if (question.contains('historial') || question.contains('segu')) {
    return const FakeReply.tools([
      FakeToolCall('get_library', {'list': 'continue_watching'}),
    ]);
  }
  final query = question
      .replaceFirst(
          RegExp(r'^(pon|ponme|reproduce|play|busca|tr[aá]iler de)\s+'), '')
      .trim();
  return FakeReply.tools([
    FakeToolCall('search_catalog', {'query': query}),
  ]);
}
