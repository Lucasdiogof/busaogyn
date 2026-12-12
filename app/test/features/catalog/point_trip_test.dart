import 'package:busaogyn/src/features/catalog/domain/point_trip.dart';
import 'package:busaogyn/src/features/catalog/domain/trip_planner.dart';
import 'package:busaogyn/src/features/transit/domain/entities/tracked_vehicle.dart';
import 'package:flutter_test/flutter_test.dart';

import 'planner_fixture.dart';

GeoPosition at(double x, double y) => GeoPosition(
  latitude: -16.70 + y / 111195,
  longitude: -49.30 + x / (111195 * 0.958),
);

void main() {
  final planner = TripPlanner(syntheticNetwork());

  test('mesmo lugar e sem ponto por perto', () {
    expect(
      planBetweenPoints(planner, at(0, 0), at(10, 10)).status,
      PointTripStatus.samePlace,
    );
    expect(
      planBetweenPoints(planner, at(30000, 30000), at(0, 0)).status,
      PointTripStatus.noStopNearOrigin,
    );
    final noDest = planBetweenPoints(planner, at(0, 0), at(30000, 30000));
    expect(noDest.status, PointTripStatus.noStopNearDestination);
    expect(noDest.originStops, isNotEmpty);
  });

  test('direta: caminhada de acesso e saída em linha reta', () {
    final p = planBetweenPoints(planner, at(-100, 0), at(2100, 0));
    expect(p.status, PointTripStatus.ok);
    final direct = p.options.firstWhere((o) => o.transfers == 0);
    expect(direct.boardStopId, 'A');
    expect(direct.alightStopId, 'C');
    expect((direct.accessM, direct.egressM), (100, 100));
    expect(direct.walkM, 200);
    expect(direct.totalM, direct.rideM + 200);
    expect(direct.lineIds, ['100']);
  });

  test('com baldeação: caminhada inclui a troca a pé', () {
    final p = planBetweenPoints(planner, at(-50, 0), at(2000, 1200));
    expect(p.status, PointTripStatus.ok);
    final t = p.options.firstWhere((o) => o.lineIds.join() == '100300');
    expect(t.transfers, 1);
    expect(t.trip.walkM, greaterThan(0));
    expect(t.walkM, t.accessM + t.trip.walkM + t.egressM);
  });

  test('ordenação por critério só usa números comprovados', () {
    final p = planBetweenPoints(planner, at(-100, 0), at(4100, 0));
    expect(p.options.length, greaterThan(1));
    for (final c in PlanCriterion.values) {
      final s = p.sorted(c);
      for (var i = 1; i < s.length; i++) {
        expect(s[i - 1].metric(c) <= s[i].metric(c), isTrue, reason: '$c');
      }
    }
    final fewest = p.sorted(PlanCriterion.fewestTransfers).first;
    expect(p.winners(fewest), contains(PlanCriterion.fewestTransfers));
    // Nenhum critério de "mais rápida".
    expect(PlanCriterion.values.map((c) => c.name), isNot(contains('fastest')));
  });

  test('rótulo de vencedor só aparece quando há o que comparar', () {
    final p = planBetweenPoints(planner, at(-100, 0), at(2100, 0));
    if (p.options.length == 1) {
      expect(p.winners(p.options.single), isEmpty);
    }
  });

  test('sem rota entre pontos cobertos', () {
    final p = planBetweenPoints(planner, at(-100, 0), at(2000, -1300));
    expect(p.status, PointTripStatus.noRoute);
    expect(p.options, isEmpty);
  });
}
