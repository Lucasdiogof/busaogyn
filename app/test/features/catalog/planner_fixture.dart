import 'dart:math' as math;

import 'package:busaogyn/src/features/catalog/domain/stop_sequence.dart';
import 'package:busaogyn/src/features/catalog/domain/transit_catalog.dart';

import 'catalog_fixture.dart';

/// Rede SINTÉTICA (metros a leste/norte de um ponto fictício):
///
///   A ─ B ─ C ─ D ─ E      linha 100 (ida A→C, volta C→A; variante 100-2 A→X→C)
///             └ F (100 m)  linha 200: C→D→E   · linha 300: F→G (baldeação a pé)
///             └ H (300 m)  linha 400: H→I     (longe demais para baldear)
///                          linha 500: C→J     (sequência só "partial")
///                          linha 600: K→L→K→M (passa duas vezes em K)
///                          linha 700: A→E     (pontos de posição incerta)
const syntheticPositions = <String, (double, double)>{
  'A': (0, 0),
  'B': (1000, 0),
  'C': (2000, 0),
  'D': (3000, 0),
  'E': (4000, 0),
  'X': (1000, 400),
  'F': (2000, 100),
  'G': (2000, 1100),
  'H': (2000, -300),
  'I': (2000, -1300),
  'J': (2500, 800),
  'K': (6000, 0),
  'L': (7000, 0),
  'M': (8000, 0),
  'Z': (9000, 9000),
  'N': (5000, 1000),
  'P1': (3000, -2000),
  'P2': (3050, -2000),
  'Q': (3050, -3000),
};

/// Plataformas da mesma estação de corredor (P1, P2) e um terminal (TA).
const _kinds = {'P1': CatalogStopKind.station, 'P2': CatalogStopKind.station};

(double, double) syntheticLatLon(String id) {
  final (x, y) = syntheticPositions[id]!;
  return (-16.70 + y / 111195, -49.30 + x / (111195 * 0.958));
}

TransitCatalog syntheticNetwork() {
  final shapes = <CatalogShape>[];
  final sequences = <StopSequence>[];
  void route(
    String variant,
    String dir,
    List<String> stops, {
    SequenceStatus status = SequenceStatus.estimated,
    double? rho = 0.9,
    Set<String> medium = const {},
    String? evidence,
  }) {
    final id = '$variant$dir';
    shapes.add(
      CatalogShape(
        id: id,
        lineId: variant.split('-').first,
        variantId: variant,
        direction: dir,
        encoded: encodePolyline([for (final s in stops) syntheticLatLon(s)]),
      ),
    );
    var along = 0.0;
    final parts = <String>[];
    for (var i = 0; i < stops.length; i++) {
      if (i > 0) {
        final (x1, y1) = syntheticPositions[stops[i - 1]]!;
        final (x2, y2) = syntheticPositions[stops[i]]!;
        along += math.sqrt(math.pow(x2 - x1, 2) + math.pow(y2 - y1, 2));
      }
      parts.add(
        '${stops[i]},${along.round()},${medium.contains(stops[i]) ? 'm' : 'h'}',
      );
    }
    sequences.add(
      StopSequence(
        shapeId: id,
        status: status,
        encoded: parts.join(';'),
        streetRho: rho,
        evidence: evidence,
      ),
    );
  }

  route('100-1', 'i', ['A', 'B', 'C']);
  route('100-1', 'v', ['C', 'B', 'A']);
  route('100-2', 'i', ['A', 'X', 'C']);
  route('200-1', 'i', ['C', 'D', 'E']);
  route('300-1', 'i', ['F', 'G'], rho: null);
  route('400-1', 'i', ['H', 'I']);
  route('500-1', 'i', ['C', 'J'], status: SequenceStatus.partial);
  route('600-1', 'i', ['K', 'L', 'K', 'M']);
  route('700-1', 'i', ['A', 'E'], medium: {'A'});
  // Só alcançável com duas baldeações a partir de B (ver testes).
  route('800-1', 'i', ['E', 'N']);
  // Ordem conferida, mas lista incompleta ('ordered'): o planejador usa.
  route(
    '950-1',
    'i',
    ['D', 'P1'],
    status: SequenceStatus.ordered,
    evidence: 'corredor',
    medium: {'P1'},
  );
  route('960-1', 'i', ['P2', 'Q'], medium: {'P2'});

  final base = fixtureCatalog();
  return TransitCatalog(
    version: base.version,
    lines: const [],
    variants: const [],
    stops: [
      for (final MapEntry(key: id, value: _) in syntheticPositions.entries)
        CatalogStop(
          id: id,
          kind: _kinds[id] ?? CatalogStopKind.ped,
          latitude: syntheticLatLon(id).$1,
          longitude: syntheticLatLon(id).$2,
          group: _kinds.containsKey(id) ? 'eixo:ESTACAO X' : null,
        ),
    ],
    shapes: shapes,
    sequences: sequences,
  );
}
