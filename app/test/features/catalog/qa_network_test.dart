import 'package:busaogyn/src/features/catalog/domain/transit_catalog.dart';
import 'package:busaogyn/src/features/catalog/domain/trip_planner.dart';
import 'package:busaogyn/src/features/fares/domain/fare_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/qa_network.dart';

/// Garante que a rede FICTÍCIA de QA gera os cenários usados na auditoria
/// visual (direta, baldeação em terminal, baldeação a pé, alimentadora).
void main() {
  final catalog = qaCatalog();
  final planner = TripPlanner(catalog);
  List<List<String>> routes(String from, String to) => [
    for (final o in planner.plan(qaStop(from), qaStop(to)).options)
      [for (final l in o.legs) l.shape.lineId],
  ];

  test('a rede de QA se declara fictícia; o catálogo real não', () {
    expect(catalog.version.synthetic, isTrue);
    expect(catalog.version.source, contains('não é dado da CMTC'));
    const real = CatalogVersion(
      id: 'x',
      source: 'CMTC',
      licenseStatus: 'pendente',
      restricted: true,
    );
    expect(real.synthetic, isFalse);
  });

  test('direta: duas linhas diretas de A a E', () {
    expect(
      routes('A', 'E'),
      containsAll([
        ['011'],
        ['033'],
      ]),
    );
  });

  test('baldeação no terminal: A → J = 011 + 044', () {
    expect(routes('A', 'J'), contains(equals(['011', '044'])));
  });

  test('baldeação a pé curta: A → G = 011 + 055', () {
    final plan = planner.plan(qaStop('A'), qaStop('G'));
    final o = plan.options.firstWhere(
      (o) => o.legs.map((l) => l.shape.lineId).join() == '011055',
    );
    expect(o.walkM, inInclusiveRange(1, 150));
  });

  test('alimentadora + troca no terminal: Meia Tarifa e R\$ 4,30', () {
    final plan = planner.plan(qaStop('H'), qaStop('E'));
    final o = plan.options.firstWhere((o) => o.legs.length == 2);
    final ids = [for (final l in o.legs) l.shape.lineId];
    expect(ids, ['032', '011']);
    final f = estimateFare(
      ids,
      PaymentMethod.busaoCard,
      firstTransferAtTerminal: true,
    );
    expect(f.cents, 430);
    expect(f.notes, [FareNote.halfFareFeederCompletes, FareNote.withinWindow]);
  });
}
