// Junta los resúmenes que deja cada escenario de la batería de regresión del
// directo (build/regresion_directo/*.json) en una tabla que se lee de un
// vistazo. Lo llama tool/regresion_directo.sh.
import 'dart:convert';
import 'dart:io';

const _columnas = [
  ('escenario', 'escenario'),
  ('resultado', 'resultado'),
  ('duracion_s', 'dura s'),
  ('avance_s', 'avanza s'),
  ('parada_max_s', 'parada máx s'),
  ('parada_sin_aviso_max_s', 'parada sin aviso s'),
  ('con_aviso_s', 'con aviso s'),
  ('atras_s', 'atrás s'),
  ('recargas', 'recargas'),
  ('conexiones', 'conexiones'),
  ('max_a_la_vez', 'a la vez'),
  ('max_por_minuto', 'por min'),
  ('empalmes', 'empalmes'),
];

void main(List<String> args) {
  final carpeta = Directory(args.isEmpty ? 'build/regresion_directo' : args[0]);
  final todos = <Map<String, Object?>>[
    for (final f in carpeta.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path)))
      if (f.path.endsWith('.json'))
        (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>(),
  ];
  if (todos.isEmpty) {
    stdout.writeln('Sin resultados en ${carpeta.path}.');
    return;
  }
  final modo = todos.first['modo'];
  stdout.writeln('# Regresión del directo — modo $modo\n');
  stdout.writeln('| ${_columnas.map((c) => c.$2).join(' | ')} |');
  stdout.writeln('|${_columnas.map((_) => '---').join('|')}|');
  for (final r in todos) {
    stdout.writeln('| ${_columnas.map((c) => r[c.$1] ?? '—').join(' | ')} |');
  }
  final total = todos.fold<num>(0, (a, r) => a + (r['duracion_s'] as num? ?? 0));
  stdout.writeln('\nTotal: ${todos.length} escenarios, $total s.');
  for (final r in todos) {
    final propios = {
      for (final e in r.entries)
        if (!_columnas.any((c) => c.$1 == e.key) &&
            !const {'modo', 'segundos', 'fallo', 'fallo_conocido', 'fallo_conocido_detalle'}
                .contains(e.key))
          e.key: e.value,
    };
    stdout.writeln('\n## ${r['escenario']} — ${r['resultado']}\n');
    if (r['fallo_conocido'] case final que?) {
      stdout.writeln('Fallo conocido: $que\n');
      stdout.writeln('  (${r['fallo_conocido_detalle']})\n');
    }
    if (r['fallo'] case final que?) stdout.writeln('Fallo: $que\n');
    stdout.writeln(propios.entries.map((e) => '${e.key}=${e.value}').join(' · '));
  }
}
