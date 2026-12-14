import 'dart:convert';
import 'dart:math' as math;

import 'package:busaogyn/src/features/catalog/data/catalog_codec.dart';
import 'package:busaogyn/src/features/catalog/domain/transit_catalog.dart';

import '../features/catalog/catalog_fixture.dart' show encodePolyline;
import '../features/catalog/planner_fixture.dart'
    show syntheticLatLon, syntheticPositions;

/// Rede 100% FICTÍCIA para validar o planejador sem o catálogo da CMTC.
/// Nomes, códigos e linhas são inventados; a geometria é a do fixture
/// sintético (metros em torno de um ponto qualquer), com um terminal.
///
///  - 011  A→B→C→D→E          direta longa (Eixo)
///  - 033  A→E                direta rápida, poucos pontos
///  - 044  C→J                baldeação no terminal (A→J: 011 + 044)
///  - 055  F→G                baldeação a pé de ~100 m (A→G: 011 + 055)
///  - 032  H→C (alimentadora) + 011: Meia Tarifa e troca em terminal
///  - 066  A→B                 linha que só existe aqui (resultado variado)
const _ids = {
  'A': '91001',
  'B': '91002',
  'C': 'T-FICT-C',
  'D': '91004',
  'E': '91005',
  'F': '91006',
  'G': '91007',
  'H': '91008',
  'J': '91009',
};

const _street = {
  'A': ('AVENIDA', 'FICTÍCIA ALFA', 'SETOR JARDIM EXEMPLO'),
  'B': ('RUA', 'DAS ACÁCIAS IMAGINÁRIAS', 'SETOR JARDIM EXEMPLO'),
  'C': ('', '', 'CENTRO IMAGINÁRIO'),
  'D': ('AVENIDA', 'CENTRAL DE TESTE', 'CENTRO IMAGINÁRIO'),
  'E': ('RUA', 'DO COMÉRCIO FICTÍCIO', 'VILA EXEMPLO'),
  'F': ('RUA', 'DOS IPÊS DE TESTE', 'CENTRO IMAGINÁRIO'),
  'G': ('AVENIDA', 'BETA IMAGINÁRIA', 'SETOR NORTE FICTÍCIO'),
  'H': ('RUA', 'DA ALIMENTADORA', 'VILA ALIMENTADORA'),
  'J': ('RUA', 'DO PARQUE FICTÍCIO', 'PARQUE EXEMPLO'),
};

const _routes = <String, (String, String, List<String>, bool)>{
  // id da linha: (nome, tipo, pontos, alimentadora)
  '011': (
    'Jardim Exemplo / Centro Imaginário',
    'Eixo',
    ['A', 'B', 'C', 'D', 'E'],
    false,
  ),
  '033': ('Direto Exemplo', 'Diametral', ['A', 'E'], false),
  '044': ('T. Fictício / Parque Exemplo', 'Radial', ['C', 'J'], false),
  '055': ('Ipês / Setor Norte', 'Radial', ['F', 'G'], false),
  '032': ('Vila Alimentadora / T. Fictício', 'Alimentadora', ['H', 'C'], true),
  '066': ('Acácias Expressa', 'Radial', ['A', 'B'], false),
};

Map<String, Object?> qaCatalogMap() {
  final lat = {for (final k in _ids.keys) k: syntheticLatLon(k)};
  double dist(String a, String b) {
    final (x1, y1) = syntheticPositions[a]!;
    final (x2, y2) = syntheticPositions[b]!;
    return math.sqrt(math.pow(x2 - x1, 2) + math.pow(y2 - y1, 2));
  }

  final lines = <List<Object?>>[];
  final variants = <List<Object?>>[];
  final shapes = <List<Object?>>[];
  final sequences = <List<Object?>>[];
  final stopLines = <String, List<String>>{};
  _routes.forEach((id, r) {
    final (name, type, stops, _) = r;
    lines.add([
      id,
      name,
      type,
      'Radial',
      ['Fictícia'],
      ['Goiânia'],
    ]);
    variants.add([
      '$id-1',
      id,
      '1',
      name,
      null,
      'ativa',
      null,
      null,
      'Goiânia',
      '2026-01-01',
    ]);
    final shapeId = '$id-1i';
    shapes.add([
      shapeId,
      id,
      '$id-1',
      'i',
      name,
      encodePolyline([for (final s in stops) lat[s]!]),
      null,
      null,
    ]);
    var along = 0.0;
    final parts = <String>[];
    for (var i = 0; i < stops.length; i++) {
      if (i > 0) along += dist(stops[i - 1], stops[i]);
      parts.add('${_ids[stops[i]]},${along.round()},h');
      stopLines.putIfAbsent(stops[i], () => []).add(id);
    }
    sequences.add([shapeId, 'estimated', false, parts.join(';'), <String>[]]);
  });

  final stops = [
    for (final k in _ids.keys)
      [
        _ids[k],
        k == 'C' ? 'terminal' : 'ped',
        _street[k]!.$1.isEmpty ? null : _street[k]!.$1,
        _street[k]!.$2.isEmpty ? null : _street[k]!.$2,
        null,
        _street[k]!.$3,
        'GOIÂNIA',
        lat[k]!.$1,
        lat[k]!.$2,
        stopLines[k] ?? <String>[],
        k == 'C' ? 'T. FICTÍCIO' : null,
      ],
  ];

  final base = Map<String, Object?>.from(
    jsonDecode(jsonEncode(_baseHeader)) as Map<String, Object?>,
  );
  return {
    ...base,
    'lines': {
      'fields': ['id', 'name', 'type', 'form', 'areas', 'cities'],
      'rows': lines,
    },
    'variants': {
      'fields': [
        'id',
        'line',
        'code',
        'name',
        'characteristic',
        'status',
        'origin',
        'destination',
        'city',
        'validFrom',
      ],
      'rows': variants,
    },
    'shapes': {
      'fields': [
        'id',
        'line',
        'variant',
        'direction',
        'description',
        'polyline',
        'lengthM',
        'sourceVertices',
      ],
      'rows': shapes,
    },
    'sequences': {
      'fields': ['shape', 'status', 'circular', 'entries', 'ambiguous'],
      'rows': sequences,
    },
    'stops': {
      'fields': [
        'id',
        'kind',
        'streetType',
        'street',
        'reference',
        'district',
        'city',
        'lat',
        'lon',
        'lines',
        'label',
      ],
      'rows': stops,
    },
  };
}

const _baseHeader = {
  'format': 'busaogyn.catalog',
  'formatVersion': 1,
  'version': {
    'id': 'qa-ficticio-1',
    'generatedAt': '2026-12-12T12:00:00+00:00',
    'source': 'QA fictício (não é dado da CMTC)',
    'referenceDates': {'lines': '2026-12-12', 'stops': '2026-12-12'},
    'licenseStatus': 'pendente',
    'restricted': true,
    'synthetic': true,
    'shapeToleranceM': 3.0,
    'timetablesDelivered': '2026-12-12',
  },
};

String qaCatalogJson() => jsonEncode(qaCatalogMap());

TransitCatalog qaCatalog() => decodeCatalog(qaCatalogJson());

/// Códigos do QA por letra do fixture, para os testes.
String qaStop(String letter) => _ids[letter]!;
