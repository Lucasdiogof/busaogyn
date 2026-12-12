import 'package:flutter/foundation.dart';

import '../../transit/domain/entities/tracked_vehicle.dart';
import '../../transit/domain/models/observed_movement.dart';
import 'nearby.dart';
import 'trip_planner.dart';

/// Viagem entre dois PONTOS QUAISQUER (localização, ponto no mapa, endereço
/// escolhido): o passageiro caminha até um ponto de embarque próximo e do
/// desembarque ao destino. Toda distância a pé aqui é em LINHA RETA: não há
/// dados de calçadas nem de travessias, então nunca é apresentada como
/// percurso real.

/// Raio de busca de pontos de embarque/desembarque (linha reta).
const pointTripRadiusM = 800.0;

/// Pontos candidatos por extremidade.
const pointTripCandidates = 4;

/// Origem e destino a menos disto contam como o mesmo lugar.
const pointTripSamePlaceM = 50.0;

enum PointTripStatus {
  ok,
  samePlace,
  noStopNearOrigin,
  noStopNearDestination,
  noRoute,
}

/// Critérios de comparação, todos mensuráveis com os dados existentes.
/// Não há "mais rápida": sem estimativa de duração confiável, ela não existe.
enum PlanCriterion {
  /// Confiança, baldeações, caminhada e distância, nessa ordem.
  recommended,
  fewestTransfers,
  leastWalk,
  shortestDistance,
  mostReliable,
}

@immutable
class PointTripOption {
  const PointTripOption(this.trip, this.accessM, this.egressM);

  final TripOption trip;

  /// Do ponto de partida ao embarque (linha reta).
  final int accessM;

  /// Do desembarque ao destino (linha reta).
  final int egressM;

  int get transfers => trip.transfers;
  int get rideM => trip.distanceM;

  /// Caminhada total em linha reta: acesso + baldeação a pé + saída.
  int get walkM => accessM + trip.walkM + egressM;

  /// Ônibus + caminhada em linha reta.
  int get totalM => rideM + walkM;

  /// Linhas (código) na ordem dos embarques, para o cálculo da tarifa.
  List<String> get lineIds => [for (final l in trip.legs) l.shape.lineId];

  String get boardStopId => trip.legs.first.board.stopId;
  String get alightStopId => trip.legs.last.alight.stopId;

  num metric(PlanCriterion c) => switch (c) {
    PlanCriterion.fewestTransfers => transfers,
    PlanCriterion.leastWalk => walkM,
    PlanCriterion.shortestDistance => totalM,
    PlanCriterion.mostReliable ||
    PlanCriterion.recommended => trip.reliability.index,
  };

  static int compare(PointTripOption a, PointTripOption b, PlanCriterion by) {
    final order = switch (by) {
      PlanCriterion.fewestTransfers => [
        a.transfers.compareTo(b.transfers),
        a.walkM.compareTo(b.walkM),
        a.rideM.compareTo(b.rideM),
      ],
      PlanCriterion.leastWalk => [
        a.walkM.compareTo(b.walkM),
        a.transfers.compareTo(b.transfers),
        a.rideM.compareTo(b.rideM),
      ],
      PlanCriterion.shortestDistance => [
        a.totalM.compareTo(b.totalM),
        a.transfers.compareTo(b.transfers),
      ],
      PlanCriterion.mostReliable || PlanCriterion.recommended => [
        a.trip.reliability.index.compareTo(b.trip.reliability.index),
        a.transfers.compareTo(b.transfers),
        a.walkM.compareTo(b.walkM),
      ],
    };
    for (final c in order) {
      if (c != 0) return c;
    }
    return TripOption.compare(a.trip, b.trip);
  }
}

@immutable
class PointTripPlan {
  const PointTripPlan(
    this.status, {
    this.options = const [],
    this.originStops = const [],
    this.destinationStops = const [],
    this.truncated = false,
  });

  final PointTripStatus status;
  final List<PointTripOption> options;

  /// Pontos candidatos considerados (para mostrar no mapa e explicar).
  final List<NearbyStop> originStops;
  final List<NearbyStop> destinationStops;
  final bool truncated;

  /// Ordena sem alterar a lista original.
  List<PointTripOption> sorted(PlanCriterion by) =>
      [...options]..sort((a, b) => PointTripOption.compare(a, b, by));

  /// Critérios em que [option] está no topo (empates incluídos): só são
  /// rotulados quando a alternativa realmente vence e há mais de uma opção.
  Set<PlanCriterion> winners(PointTripOption option) => {
    if (options.length > 1)
      for (final c in PlanCriterion.values.skip(1))
        if (option.metric(c) == options.map((o) => o.metric(c)).reduce(_min) &&
            options.any((o) => o.metric(c) != option.metric(c)))
          c,
  };

  static num _min(num a, num b) => a < b ? a : b;
}

PointTripPlan planBetweenPoints(
  TripPlanner planner,
  GeoPosition origin,
  GeoPosition destination, {
  double radiusM = pointTripRadiusM,
  int candidates = pointTripCandidates,
}) {
  if (geoDistanceMeters(origin, destination) < pointTripSamePlaceM) {
    return const PointTripPlan(PointTripStatus.samePlace);
  }
  List<NearbyStop> near(GeoPosition at) => nearbyStops(
    planner.catalog,
    at,
    limit: 1 << 30,
    radiusM: radiusM,
  ).where((n) => planner.covers(n.stop.id)).take(candidates).toList();

  final from = near(origin);
  final to = near(destination);
  if (from.isEmpty) {
    return const PointTripPlan(PointTripStatus.noStopNearOrigin);
  }
  if (to.isEmpty) {
    return PointTripPlan(
      PointTripStatus.noStopNearDestination,
      originStops: from,
    );
  }
  // Mesmas linhas na mesma ordem: fica a de menor caminhada total.
  final best = <String, PointTripOption>{};
  var truncated = false;
  for (final o in from) {
    for (final d in to) {
      if (o.stop.id == d.stop.id) continue;
      final plan = planner.plan(o.stop.id, d.stop.id);
      truncated |= plan.truncated;
      for (final t in plan.options) {
        final option = PointTripOption(t, o.meters, d.meters);
        final key =
            '${t.key}|${t.legs.map((l) => l.shape.variantId).join('>')}';
        final cur = best[key];
        if (cur == null ||
            PointTripOption.compare(option, cur, PlanCriterion.leastWalk) < 0) {
          best[key] = option;
        }
      }
    }
  }
  final options = best.values.toList()
    ..sort(
      (a, b) => PointTripOption.compare(a, b, PlanCriterion.fewestTransfers),
    );
  if (options.isEmpty) {
    return PointTripPlan(
      PointTripStatus.noRoute,
      originStops: from,
      destinationStops: to,
      truncated: truncated,
    );
  }
  return PointTripPlan(
    PointTripStatus.ok,
    options: List.unmodifiable(options.take(plannerMaxOptions)),
    originStops: from,
    destinationStops: to,
    truncated: truncated,
  );
}
