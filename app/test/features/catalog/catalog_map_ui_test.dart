import 'dart:convert';
import 'dart:ui' as ui;

import 'package:busaogyn/src/app.dart';
import 'package:busaogyn/src/core/location/location_service.dart';
import 'package:busaogyn/src/core/share/share_text.dart';
import 'package:busaogyn/src/features/saved_stops/data/memory_saved_stops_store.dart';
import 'package:busaogyn/src/features/saved_stops/domain/saved_stop.dart';
import 'package:busaogyn/src/features/saved_stops/domain/saved_stops_store.dart';
import 'package:busaogyn/src/features/catalog/data/catalog_codec.dart';
import 'package:busaogyn/src/features/catalog/domain/transit_catalog.dart';
import 'package:busaogyn/src/features/transit/domain/entities/arrival.dart';
import 'package:busaogyn/src/features/transit/domain/entities/tracked_vehicle.dart';
import 'package:busaogyn/src/features/transit/domain/models/transit_snapshot.dart';
import 'package:busaogyn/src/features/transit/domain/repositories/transit_repository.dart';
import 'package:busaogyn/src/features/transit/presentation/cubit/stop_arrivals_cubit.dart';
import 'package:busaogyn/src/features/transit/presentation/widgets/home_chrome.dart';
import 'package:busaogyn/src/features/transit/presentation/widgets/search_header.dart';
import 'package:busaogyn/src/features/transit/presentation/widgets/tracked_vehicle_map.dart';
import '../../support/qa_network.dart';
import '../../support/tooltip_finder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';
import 'planner_fixture.dart' show syntheticLatLon;

final _now = DateTime(2026, 10, 27, 17);

/// Ônibus 90001 na linha 001, andando para leste pelo trajeto de ida da
/// fixture (uma posição nova a cada consulta, com `fetchedAt` crescente).
class _Repository implements TransitRepository {
  _Repository({required this.routeName});

  final String? routeName;
  final String destination = 'CENTRO IMAGINARIO';
  var _calls = 0;

  @override
  Future<TransitSnapshot<List<ArrivalGroup>>> getArrivals(
    String stopId,
  ) async => TransitSnapshot(
    data: const [
      ArrivalGroup(
        routeId: '001',
        destination: 'CENTRO IMAGINARIO',
        next: Arrival(
          vehicleId: 'rmtc:90001',
          vehicleNumber: '90001',
          minutes: 3,
          plannedArrival: null,
          predictedArrival: null,
          realtime: true,
          quality: ArrivalQuality.realtime,
        ),
        following: null,
      ),
    ],
    fetchedAt: _now,
    stale: false,
    ageSeconds: 0,
  );

  @override
  Future<TransitSnapshot<TrackedVehicle?>> getVehiclePosition({
    required String vehicleNumber,
    required String stopId,
  }) async {
    final i = _calls++;
    return TransitSnapshot<TrackedVehicle?>(
      data: TrackedVehicle(
        id: 'rmtc:90001',
        vehicleNumber: '90001',
        routeId: '001',
        routeName: routeName,
        destination: destination,
        position: GeoPosition(
          latitude: -16.6801,
          longitude: -49.290 + i * 0.004,
        ),
        accessible: null,
        punctuality: VehiclePunctuality.unknown,
      ),
      fetchedAt: _now.add(Duration(seconds: 15 * i)),
      stale: false,
      ageSeconds: 0,
    );
  }
}

/// Sem internet: toda consulta falha.
class _OfflineRepository extends _Repository {
  _OfflineRepository() : super(routeName: null);

  @override
  Future<TransitSnapshot<List<ArrivalGroup>>> getArrivals(String stopId) =>
      Future.error(Exception('sem conexão'));

  @override
  Future<TransitSnapshot<TrackedVehicle?>> getVehiclePosition({
    required String vehicleNumber,
    required String stopId,
  }) => Future.error(Exception('sem conexão'));
}

/// Localização de mentira: devolve a posição ou lança o problema; conta
/// pedidos e aberturas dos ajustes.
class _FakeLocation implements LocationService {
  _FakeLocation.ok({
    this.accuracy = 12,
    this.fix = const GeoPosition(latitude: -16.6805, longitude: -49.2605),
  }) : problem = null;
  _FakeLocation.failing(LocationProblem this.problem)
    : fix = null,
      accuracy = 0;

  final LocationProblem? problem;
  final GeoPosition? fix;
  final double accuracy;
  var calls = 0;
  final settingsOpened = <LocationProblem>[];

  @override
  Future<LocationFix> current() async {
    calls++;
    if (problem case final p?) throw LocationFailure(p);
    return LocationFix(fix!, accuracy);
  }

  @override
  Future<void> openSettings(LocationProblem problem) async =>
      settingsOpened.add(problem);
}

/// Conta quantas vezes a superfície do mapa é criada.
class _CountingMap extends StatefulWidget {
  const _CountingMap();
  static var created = 0;

  @override
  State<_CountingMap> createState() => _CountingMapState();
}

class _CountingMapState extends State<_CountingMap> {
  @override
  void initState() {
    super.initState();
    _CountingMap.created++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Future<void> _pump(
  WidgetTester tester,
  _Repository repo, {
  Size size = const Size(390, 844),
  TransitCatalog? catalog,
  LocationService? location,
  SavedStopsStore? savedStopsStore,
  bool noCatalog = false,
  DateTime Function()? clock,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  _CountingMap.created = 0;
  await tester.pumpWidget(
    BusaoGynApp(
      locale: const Locale('pt'),
      repository: repo,
      trackingRefreshInterval: const Duration(seconds: 15),
      arrivalsRefreshInterval: null,
      secondaryRefreshInterval: null,
      mapBuilder: (context, params) => const _CountingMap(),
      clock: clock ?? () => _now,
      catalog: noCatalog ? null : catalog ?? fixtureCatalog(),
      locationService: location ?? _FakeLocation.ok(),
      savedStopsStore: savedStopsStore,
    ),
  );
  await tester.pumpAndSettle();
}

TransitMap _map(WidgetTester tester) =>
    tester.widget<TransitMap>(find.byType(TransitMap));

List<Map<String, dynamic>> _features(Map<String, dynamic> c) =>
    (c['features'] as List).cast<Map<String, dynamic>>();

/// Em telas estreitas o rótulo do dock vira uma palavra por linha.
Finder _dock(String label) => find
    .descendant(
      of: find.byType(NavDock),
      matching: find.byWidgetPredicate(
        // Com rótulo partido em palavras (uma por Text), a última identifica.
        (w) =>
            w is Text && (w.data == label || w.data == label.split(' ').last),
      ),
    )
    .first;

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await _settle(tester);
  await tester.tap(finder);
  await _settle(tester);
}

const _ida =
    'catalog-shape-001-1i - T. FICTICIO NORTE / CENTRO IMAGINARIO - IDA';
const _volta =
    'catalog-shape-001-1v - T. FICTICIO NORTE / CENTRO IMAGINARIO - VOLTA';

Future<void> _startTracking(WidgetTester tester) async {
  final context = tester.element(find.byType(NavDock));
  await context.read<StopArrivalsCubit>().load('00294');
  await tester.pumpAndSettle();
  await context.read<StopArrivalsCubit>().track('90001');
  await _settle(tester);
}

/// Com tracking ativo o status ao vivo redesenha sempre: pumpAndSettle não
/// termina. Avança o tempo o suficiente para animações e consultas.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  _stageCTests();
  _accessibilityTests();
  _lifecycleTests();

  testWidgets(
    'pontos sempre no mapa; ponto tocado abre o detalhe e é destacado',
    (tester) async {
      await _pump(tester, _Repository(routeName: null));
      final network = _map(tester).network!;
      expect(_features(network.stops), hasLength(4));
      expect(_features(network.selectedStop), isEmpty);

      _map(tester).onStopTap!('1201');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('catalog-stop-facts-1201')),
        findsOneWidget,
      );
      final selected = _features(_map(tester).network!.selectedStop);
      expect(selected.single['properties']['id'], '1201');
      final focus = _map(tester).network!.focus!;
      expect((focus.point!.latitude, focus.point!.longitude), (-16.8, -49.24));
    },
  );

  testWidgets('busca foca o mapa no ponto escolhido', (tester) async {
    await _pump(tester, _Repository(routeName: null));
    await tester.enterText(
      find.descendant(
        of: find.byType(SearchHeader),
        matching: find.byType(TextField),
      ),
      'trindade',
    );
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-stop-1202');
    expect(_map(tester).network!.focus!.point!.longitude, -49.49);
  });

  testWidgets('linha: trajeto no mapa, alterna ida/volta e variante, limpa', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    await tester.tap(_dock('Linhas'));
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-line-001');

    // Abre com a variante principal, ida, enquadrada.
    var route = _features(_map(tester).network!.route);
    expect(
      route
          .where((f) => f['properties']['active'] == true)
          .single['properties']['dir'],
      'i',
    );
    expect(_map(tester).network!.focus!.bounds, isNotNull);
    expect(find.text('No mapa: 001-1 · Ida'), findsOneWidget);
    expect(_features(_map(tester).network!.routeStops), hasLength(2));
    expect(_features(_map(tester).network!.routeEnds), hasLength(2));

    await _tapKey(tester, _volta);
    route = _features(_map(tester).network!.route);
    expect(
      route
          .where((f) => f['properties']['active'] == true)
          .single['properties']['dir'],
      'v',
    );
    expect(find.text('No mapa: 001-1 · Volta'), findsOneWidget);

    await _tapKey(
      tester,
      'catalog-shape-001-2i - T. FICTICIO NORTE / HOSPITAL TESTE - IDA',
    );
    route = _features(_map(tester).network!.route);
    expect(
      route
          .where((f) => f['properties']['active'] == true)
          .single['properties']['variant'],
      '001-2',
    );

    await _tapKey(tester, 'catalog-clear-route');
    expect(_features(_map(tester).network!.route), isEmpty);
    expect(find.byKey(const ValueKey('catalog-route-banner')), findsNothing);

    await _tapKey(tester, _ida);
    await _tapKey(tester, 'catalog-line-back');
    expect(_features(_map(tester).network!.route), isEmpty);
    expect(_CountingMap.created, 1);
  });

  testWidgets('linha sem trajeto no catálogo não desenha nada', (tester) async {
    await _pump(tester, _Repository(routeName: null));
    await tester.tap(_dock('Linhas'));
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-line-NS9');
    expect(_features(_map(tester).network!.route), isEmpty);
    expect(find.byKey(const ValueKey('catalog-route-banner')), findsNothing);
  });

  testWidgets('Meu ônibus: associação confirmada desenha oficial + futuro', (
    tester,
  ) async {
    await _pump(
      tester,
      _Repository(routeName: 'T. Fictício Norte / Centro Imaginário'),
    );
    await _startTracking(tester);
    await tester.tap(find.byKey(const ValueKey('tracking-bar-open')));
    await _settle(tester);

    // Uma amostra só: variante achada, sentido ainda não confirmado.
    expect(find.byKey(const ValueKey('route-match-pending')), findsOneWidget);
    expect(
      find.textContaining('o mapa não mostra percurso futuro'),
      findsOneWidget,
    );
    expect(_features(_map(tester).network!.trackRoute), isEmpty);
    expect(find.byKey(const ValueKey('next-stops')), findsNothing);

    // Duas atualizações de GPS andando para leste: confirmado.
    await tester.pump(const Duration(seconds: 15));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 15));
    await _settle(tester);
    expect(find.byKey(const ValueKey('route-match-confirmed')), findsOneWidget);
    final track = _features(_map(tester).network!.trackRoute);
    expect(track.map((f) => f['properties']['kind']), ['official', 'future']);
    expect(find.textContaining('Sem previsão de horário'), findsOneWidget);
    // O aviso do cartão acompanha o que o mapa desenha (Etapa F, F-2).
    expect(
      find.textContaining('o mapa não mostra percurso futuro'),
      findsNothing,
    );
    expect(
      find.textContaining('vem do trajeto oficial e é estimado'),
      findsOneWidget,
    );
    // Sequência estimada confiável: próximos pontos, o 1º em destaque
    // (1202, a 500 m, já ficou para trás).
    expect(find.byKey(const ValueKey('next-stops')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('next-stops-confident-true')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('next-stop-0')),
        matching: find.textContaining('00294'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('next-stop-2')), findsNothing);
    expect(
      find.textContaining('Sem previsão de chegada por ponto'),
      findsOneWidget,
    );

    // Confirmado: o rastro desenhado segue o trajeto oficial (não corta
    // quarteirões entre leituras do GPS).
    final trail = _map(tester).observedTrail;
    expect(trail.length, greaterThanOrEqualTo(2));
    expect(
      trail.last.longitude,
      closeTo(_map(tester).position!.longitude, 1e-3),
    );
    expect(_map(tester).vehicleNumber, '90001');
    expect(_CountingMap.created, 1);
    context(tester).read<StopArrivalsCubit>().stopTracking();
  });

  testWidgets('Meu ônibus: itinerário desconhecido recusa e não desenha', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: 'Itinerário que não existe'));
    await _startTracking(tester);
    await tester.tap(find.byKey(const ValueKey('tracking-bar-open')));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 15));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 15));
    await _settle(tester);
    expect(find.byKey(const ValueKey('route-match-ambiguous')), findsOneWidget);
    expect(
      find.textContaining('o itinerário informado não está no cadastro'),
      findsOneWidget,
    );
    expect(_features(_map(tester).network!.trackRoute), isEmpty);
    expect(_map(tester).observedTrail, hasLength(3));
    context(tester).read<StopArrivalsCubit>().stopTracking();
  });

  testWidgets('tema e abas não recriam o mapa nem perdem rota e tracking', (
    tester,
  ) async {
    await _pump(
      tester,
      _Repository(routeName: 'T. Fictício Norte / Centro Imaginário'),
    );
    await _startTracking(tester);
    await tester.tap(_dock('Linhas'));
    await _settle(tester);
    await _tapKey(tester, 'catalog-line-001');
    await tester.tap(find.byTip('Ajustes'));
    await _settle(tester);
    await tester.tap(find.text('Noturno'));
    await _settle(tester);
    await tester.tap(_dock('Salvos'));
    await _settle(tester);
    expect(_CountingMap.created, 1);
    expect(_features(_map(tester).network!.route), hasLength(3));
    expect(_map(tester).vehicleNumber, '90001');
    expect(tester.takeException(), isNull);
    context(tester).read<StopArrivalsCubit>().stopTracking();
  });

  testWidgets('horários: tipo de dia, validade, marcas e filtro por código', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    await tester.tap(_dock('Linhas'));
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-line-001');
    await tester.ensureVisible(find.byKey(const ValueKey('timetable-001')));
    await tester.pumpAndSettle();

    // 27/10/2026 é terça: abre em dias úteis, com aviso de vigência.
    expect(find.byKey(const ValueKey('timetable-recent')), findsOneWidget);
    expect(find.textContaining('vigência não confirmada'), findsOneWidget);
    final times = find.byKey(const ValueKey('timetable-times-weekday'));
    final clocks = tester
        .widgetList<Text>(
          find.descendant(of: times, matching: find.byType(Text)),
        )
        .map((t) => t.data)
        .where((t) => RegExp(r'^\d\d:\d\d$').hasMatch(t ?? ''))
        .toList();
    expect(clocks, ['05:30', '05:45', '06:00', '06:40', '08:20', '00:15']);
    expect(find.text('6 partidas'), findsOneWidget);
    expect(find.text('06:40'), findsOneWidget); // duplicidade exibida uma vez
    expect(find.textContaining('×2: repetido na planilha'), findsOneWidget);
    expect(find.textContaining('+1'), findsWidgets);
    expect(find.textContaining('MI'), findsWidgets);
    expect(find.textContaining('não de passagem nos pontos'), findsOneWidget);
    expect(find.text('Planilha: Fictício · OSO 0001/2026'), findsOneWidget);
    expect(find.text('001-7 (sem cadastro)'), findsOneWidget);

    await _tapKey(tester, 'timetable-code-001-2');
    expect(find.text('1 partida'), findsOneWidget);
    await _tapKey(tester, 'timetable-code-all');
    await _tapKey(tester, 'timetable-day-saturday');
    expect(find.text('1 partida'), findsOneWidget);
    await _tapKey(tester, 'timetable-day-sundayHoliday');
    expect(find.byKey(const ValueKey('timetable-empty-day')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('horários antigos só com aviso; sem dados, indisponível', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    await tester.tap(_dock('Linhas'));
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-line-042');
    await tester.ensureVisible(find.byKey(const ValueKey('timetable-042')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-old')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-times-weekday')), findsNothing);
    await _tapKey(tester, 'timetable-show-old');
    expect(find.byKey(const ValueKey('timetable-old-shown')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('timetable-times-weekday')),
      findsOneWidget,
    );

    await _tapKey(tester, 'catalog-line-back');
    await _tapKey(tester, 'catalog-line-NS9');
    await tester.ensureVisible(find.byKey(const ValueKey('timetable-NS9')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timetable-insufficient')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('timetable-times-weekday')), findsNothing);
  });

  testWidgets('sequência: estimada na ida, sem ordem na volta, nenhuma', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    await tester.tap(_dock('Linhas'));
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-line-001');
    expect(find.byKey(const ValueKey('sequence-estimated')), findsOneWidget);
    expect(find.text('PARADAS ESTIMADAS · IDA (3)'), findsOneWidget);
    expect(find.textContaining('Não é a sequência oficial'), findsOneWidget);
    expect(find.textContaining('posição incerta'), findsOneWidget);
    expect(find.textContaining('1 ponto ficou de fora'), findsOneWidget);
    expect(find.byKey(const ValueKey('sequence-stop-2')), findsOneWidget);

    await _tapKey(tester, _volta);
    expect(find.byKey(const ValueKey('sequence-partial')), findsOneWidget);
    expect(find.text('PONTOS PERTO DESTE TRAJETO (2)'), findsOneWidget);
    expect(
      find.textContaining('Sem confiança suficiente para ordenar'),
      findsOneWidget,
    );

    await _tapKey(
      tester,
      'catalog-shape-001-2i - T. FICTICIO NORTE / HOSPITAL TESTE - IDA',
    );
    expect(find.byKey(const ValueKey('sequence-none')), findsOneWidget);

    // Toque numa parada abre o ponto; o itinerário volta ao trajeto e o
    // reenquadra (mesmo trajeto já ativo).
    await _tapKey(tester, _ida);
    await _tapKey(tester, 'sequence-stop-1');
    expect(
      find.byKey(const ValueKey('catalog-stop-facts-00294')),
      findsOneWidget,
    );
    final pointFocus = _map(tester).network!.focus!;
    expect(pointFocus.point, isNotNull);
    // Painel expandido: a troca de conteúdo cancela a animação da folha;
    // o enquadramento não pode ficar esperando por ela.
    await tester.drag(
      find.byType(DraggableScrollableSheet),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await _tapKey(
      tester,
      'itinerary-001-1i - T. FICTICIO NORTE / CENTRO IMAGINARIO - IDA',
    );
    final routeFocus = _map(tester).network!.focus!;
    expect(routeFocus.bounds, isNotNull);
    expect(routeFocus.serial, greaterThan(pointFocus.serial));
  });

  testWidgets('ponto: contexto no itinerário abre a linha com o trajeto', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    _map(tester).onStopTap!('00294');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('itinerary-00294')), findsOneWidget);
    expect(find.text('001-1 · Ida — parada 2 de 3'), findsOneWidget);
    expect(find.text('042-1 · Ida — parada 1 de 2'), findsOneWidget);
    await _tapKey(
      tester,
      'itinerary-001-1i - T. FICTICIO NORTE / CENTRO IMAGINARIO - IDA',
    );
    expect(
      find.byKey(const ValueKey('catalog-line-detail-001')),
      findsOneWidget,
    );
    expect(find.text('No mapa: 001-1 · Ida'), findsOneWidget);
    // Enquadra o trajeto (não fica no ponto).
    expect(_map(tester).network!.focus!.bounds, isNotNull);

    // Ponto sem sequência confiável: sem bloco de itinerário (sem ruído).
    _map(tester).onStopTap!('40999');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('itinerary-40999')), findsNothing);
  });

  testWidgets('offline: horários e sequência vêm só do catálogo', (
    tester,
  ) async {
    await _pump(tester, _OfflineRepository());
    await tester.tap(_dock('Linhas'));
    await tester.pumpAndSettle();
    await _tapKey(tester, 'catalog-line-001');
    expect(find.byKey(const ValueKey('sequence-estimated')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('timetable-001')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timetable-times-weekday')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('planejador: minha localização como origem, tarifa e pagamento', (
    tester,
  ) async {
    final location = _FakeLocation.ok(
      accuracy: 20,
      // ~30 m do ponto 'trindade' (-16.65, -49.49).
      fix: const GeoPosition(latitude: -16.6502, longitude: -49.4902),
    );
    await _pump(tester, _Repository(routeName: null), location: location);
    await _tapKey(tester, 'dock-plan');
    expect(location.calls, 0, reason: 'só pede a posição por ação do usuário');
    await _tapKey(tester, 'planner-my-location');
    expect(location.calls, 1);
    expect(find.byKey(const ValueKey('planner-origin-point')), findsOneWidget);
    expect(find.text('Minha localização'), findsOneWidget);
    expect(find.text('± 20 m'), findsOneWidget);

    await _tapKey(tester, 'planner-pick-destination');
    _map(tester).onStopTap!('1201');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-search');
    expect(find.byKey(const ValueKey('planner-option-0')), findsOneWidget);
    expect(find.textContaining('Ponto de embarque a ~'), findsOneWidget);
    expect(find.textContaining('não são o percurso a pé'), findsWidgets);
    expect(find.textContaining('conferidas em 12/12/2026'), findsOneWidget);

    // Tarifa: Bilhete Único não multiplica, e a condição vem junto do valor.
    expect(find.textContaining('R\$ 4,30'), findsWidgets);
    expect(find.textContaining('R\$ 8,60'), findsNothing);
    expect(find.textContaining('o valor não é garantido'), findsOneWidget);
    // Outros meios: sem faixa inventada, "valor a confirmar".
    await _tapKey(tester, 'planner-pay-contactlessBank');
    expect(find.textContaining('Valor a confirmar'), findsOneWidget);
    expect(find.textContaining('R\$ 8,60'), findsNothing);
    expect(find.textContaining('não está documentada'), findsOneWidget);
    // Viagem por coordenada não vai para Salvos; inverter fica desligado.
    expect(find.byKey(const ValueKey('planner-save')), findsNothing);
    // Inverter leva a coordenada para o destino, sem o rótulo de localização.
    await _tapKey(tester, 'planner-swap');
    expect(find.byKey(const ValueKey('planner-destination-point')), findsOne);
    expect(find.byKey(const ValueKey('planner-origin-point')), findsNothing);
    expect(find.textContaining('Minha localização'), findsNothing);
    await _tapKey(tester, 'planner-clear-origin');
    expect(find.byKey(const ValueKey('planner-origin-point')), findsNothing);
    expect(_CountingMap.created, 1);
  });

  testWidgets('planejador: permissão de localização negada', (tester) async {
    final location = _FakeLocation.failing(LocationProblem.denied);
    await _pump(tester, _Repository(routeName: null), location: location);
    await _tapKey(tester, 'dock-plan');
    await _tapKey(tester, 'planner-my-location');
    expect(
      find.byKey(const ValueKey('planner-location-problem')),
      findsOneWidget,
    );
    expect(find.textContaining('Sem permissão de localização'), findsOneWidget);
    expect(find.byKey(const ValueKey('planner-origin-point')), findsNothing);
    // A busca por ponto continua disponível.
    expect(find.byKey(const ValueKey('planner-input-origin')), findsOneWidget);
  });

  testWidgets('planejador: origem e destino por toque livre no mapa', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null), catalog: qaCatalog());
    await _tapKey(tester, 'dock-plan');
    GeoPosition near(String letter, double dLat) => GeoPosition(
      latitude: syntheticLatLon(letter).$1 + dLat,
      longitude: syntheticLatLon(letter).$2,
    );

    // Fora do modo "escolher no mapa", o toque livre não faz nada.
    _map(tester).onMapPoint!(near('A', 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('planner-origin-point')), findsNothing);

    await _tapKey(tester, 'planner-pick-origin');
    _map(tester).onMapPoint!(near('A', 0.0003)); // ~33 m de A
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('planner-origin-point')), findsOneWidget);
    expect(find.text('Ponto escolhido no mapa'), findsOneWidget);
    // Só uma coordenada: o marcador "from" aparece e não há caminho a pé.
    var plan = _features(_map(tester).network!.plan);
    expect([for (final f in plan) f['properties']['kind']], ['from']);

    await _tapKey(tester, 'planner-pick-destination');
    _map(tester).onMapPoint!(near('E', -0.0003));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('planner-destination-point')),
      findsOneWidget,
    );
    await _tapKey(tester, 'planner-search');
    expect(find.byKey(const ValueKey('planner-option-0')), findsOneWidget);
    expect(find.textContaining('R\$ 4,30'), findsWidgets);
    expect(find.textContaining('em linha reta'), findsWidgets);
    // Com resultados, a dica de abertura sai para dar espaço ao painel.
    expect(find.textContaining('Funciona sem internet'), findsNothing);
    plan = _features(_map(tester).network!.plan);
    final kinds = [for (final f in plan) f['properties']['kind']];
    expect(kinds, containsAll(['from', 'to', 'leg1']));
    expect(kinds, isNot(contains('walk')));

    // Inverter troca as coordenadas e limpa o resultado.
    await _tapKey(tester, 'planner-swap');
    expect(find.byKey(const ValueKey('planner-origin-point')), findsOneWidget);
    expect(find.byKey(const ValueKey('planner-option-0')), findsNothing);

    // Limpar a coordenada e escolher um ponto de ônibus volta ao modo normal.
    await _tapKey(tester, 'planner-clear-origin');
    await _tapKey(tester, 'planner-pick-origin');
    _map(tester).onStopTap!(qaStop('B'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('planner-origin-${qaStop('B')}')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('planner-origin-point')), findsNothing);
  });

  testWidgets('planejador: origem pela busca, destino no mapa, baldeação', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    await _tapKey(tester, 'dock-plan');
    expect(find.byKey(const ValueKey('trip-planner')), findsOneWidget);
    expect(find.textContaining('Funciona sem internet'), findsOneWidget);

    // Origem pela busca local (nada sai do aparelho).
    await tester.enterText(
      find.byKey(const ValueKey('planner-input-origin')),
      'trindade',
    );
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-result-origin-1202');
    expect(find.byKey(const ValueKey('planner-origin-1202')), findsOneWidget);
    // O mapa vai até a origem escolhida.
    expect(_map(tester).network!.focus!.point!.longitude, -49.49);

    // Destino tocando no mapa: preenche o campo, não abre o ponto.
    await _tapKey(tester, 'planner-pick-destination');
    expect(
      find.byKey(const ValueKey('planner-picking-destination')),
      findsOneWidget,
    );
    _map(tester).onStopTap!('1201');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('planner-destination-1201')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('catalog-stop-facts-1201')), findsNothing);

    await _tapKey(tester, 'planner-search');
    expect(find.byKey(const ValueKey('planner-option-0')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('planner-reliability-estimated')),
      findsOneWidget,
    );
    expect(find.text('2 ônibus · 1 baldeação'), findsOneWidget);
    // Extensão no formato do idioma (vírgula em pt), medida no trajeto.
    expect(find.textContaining('3,8 km pelo trajeto'), findsOneWidget);
    expect(find.textContaining('Sem tempo de viagem'), findsOneWidget);

    // Mapa: dois trechos, pontos da viagem, pontos gerais fora, enquadrado.
    final network = _map(tester).network!;
    final kinds = [
      for (final f in _features(network.plan)) f['properties']['kind'],
    ];
    expect(kinds, ['leg1', 'leg2', 'origin', 'transfer', 'destination']);
    expect(_features(network.stops), isEmpty);
    expect(network.focus!.bounds, isNotNull);
    expect(_features(network.route), isEmpty);

    // Inverter: limpa o resultado; o contrário não tem evidência.
    await _tapKey(tester, 'planner-swap');
    expect(_features(_map(tester).network!.plan), isEmpty);
    await _tapKey(tester, 'planner-search');
    expect(
      find.byKey(const ValueKey('planner-status-noRoute')),
      findsOneWidget,
    );

    // Mesmo ponto: depois da busca os campos voltam por "Alterar pesquisa".
    await _tapKey(tester, 'planner-edit');
    await _tapKey(tester, 'planner-clear-destination');
    await _tapKey(tester, 'planner-pick-destination');
    _map(tester).onStopTap!('1201');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-search');
    expect(
      find.byKey(const ValueKey('planner-status-sameStop')),
      findsOneWidget,
    );

    // Sair de Planejar volta ao mapa normal sem recriar o mapa; a viagem
    // fica guardada para quando voltar.
    await _tapKey(tester, 'dock-stop');
    expect(find.byKey(const ValueKey('trip-planner')), findsNothing);
    expect(_features(_map(tester).network!.plan), isEmpty);
    expect(_features(_map(tester).network!.stops), hasLength(4));
    expect(_CountingMap.created, 1);
  });

  for (final size in const [Size(375, 812), Size(390, 844)]) {
    testWidgets(
      'planejador: após a busca o resumo libera espaço e Alterar volta '
      'aos campos (${size.width.toInt()}×${size.height.toInt()})',
      (tester) async {
        await _pump(tester, _Repository(routeName: null), size: size);
        await _tapKey(tester, 'dock-plan');
        await _tapKey(tester, 'planner-pick-origin');
        _map(tester).onStopTap!('1202');
        await _settle(tester);
        await _tapKey(tester, 'planner-pick-destination');
        _map(tester).onStopTap!('1201');
        await _settle(tester);
        await _tapKey(tester, 'planner-search');
        await _settle(tester);

        expect(find.byKey(const ValueKey('planner-summary')), findsOneWidget);
        expect(find.byKey(const ValueKey('planner-search')), findsNothing);
        // A primeira alternativa já está dentro da tela, sem rolar.
        final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
        final card = tester.getRect(
          find.byKey(const ValueKey('planner-option-0')),
        );
        expect(card.top, lessThan(screen.height * 0.75));
        // Linha, embarque, tarifa e a ação do 1º cartão ficam acima do dock.
        final dockTop = screen.height - 96;
        for (final part in ['planner-fare-', 'planner-show-']) {
          final r = tester.getRect(
            find
                .byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey &&
                      '${(w.key as ValueKey).value}'.startsWith(part),
                )
                .first,
          );
          expect(r.bottom, lessThan(dockTop), reason: part);
          // O painel subiu (80%+): a tarifa começa na metade de cima da tela.
          if (part == 'planner-fare-') {
            expect(r.top, lessThan(screen.height * 0.4));
          }
        }
        expect(find.byKey(const ValueKey('planner-option-0')), findsOneWidget);

        await _tapKey(tester, 'planner-edit');
        expect(find.byKey(const ValueKey('planner-summary')), findsNothing);
        expect(find.byKey(const ValueKey('planner-search')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('planner-origin-1202')),
          findsOneWidget,
        );
        // Nova busca recolhe os campos de novo.
        await _tapKey(tester, 'planner-search');
        await _settle(tester);
        expect(find.byKey(const ValueKey('planner-summary')), findsOneWidget);
      },
    );
  }

  testWidgets('planejador funciona offline e não mexe no tracking', (
    tester,
  ) async {
    await _pump(tester, _OfflineRepository());
    await _tapKey(tester, 'dock-plan');
    await _tapKey(tester, 'planner-pick-origin');
    _map(tester).onStopTap!('1202');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-pick-destination');
    _map(tester).onStopTap!('00294');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-search');
    expect(find.text('1 ônibus · direto'), findsOneWidget);
    expect(_map(tester).vehicleNumber, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'planejador: campo Destino tem nome próprio com a origem escolhida',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, _OfflineRepository());
      await _tapKey(tester, 'dock-plan');
      await _tapKey(tester, 'planner-pick-origin');
      _map(tester).onStopTap!('1202');
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('planner-input-destination'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      final node = tester.getSemantics(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      // Leitor de tela: só o nome do campo, não o aviso nem o cartão da origem.
      expect(node.label, isNot(contains('baldeações')));
      expect(node.label, isNot(contains('Origem')));
      handle.dispose();
    },
  );

  testWidgets('teclado aberto no celular: o campo do planejador fica à vista', (
    tester,
  ) async {
    await _pump(tester, _OfflineRepository());
    await _tapKey(tester, 'dock-plan');
    await tester.tap(find.byKey(const ValueKey('planner-input-origin')));
    // Teclado do iPhone: ~ 336 pt.
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pumpAndSettle();
    final field = tester.getRect(
      find.byKey(const ValueKey('planner-input-origin')),
    );
    expect(field.bottom, lessThanOrEqualTo(844 - 336), reason: '$field');
    expect(field.top, greaterThanOrEqualTo(0));
    // Painel na altura máxima: cabe ao menos uma sugestão abaixo do campo.
    expect(844 - 336 - field.bottom, greaterThan(48), reason: '$field');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'teclado aberto no Destino: o campo sobe e sobra espaço para sugestões',
    (tester) async {
      await _pump(tester, _OfflineRepository());
      await _tapKey(tester, 'dock-plan');
      await _tapKey(tester, 'planner-pick-origin');
      _map(tester).onStopTap!('1202');
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('planner-input-destination'));
      // Foca sem rolar: o teste mede só o que o app faz ao focar.
      await tester.showKeyboard(input);
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      await tester.pumpAndSettle();
      await tester.enterText(input, 'rua');
      // Deixa o ensureVisible adiado (250 ms) do campo disparar.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final field = tester.getRect(input);
      const keyboardTop = 844 - 336;
      expect(field.bottom, lessThanOrEqualTo(keyboardTop), reason: '$field');
      // A 1ª sugestão fica inteira acima do teclado.
      final first = tester.getRect(
        find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'planner-result-destination-',
                  ),
            )
            .first,
      );
      expect(first.bottom, lessThanOrEqualTo(keyboardTop), reason: '$first');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'trajeto escolhido recolhe o painel com a alça e o resumo à vista',
    (tester) async {
      await _pump(tester, _Repository(routeName: null));
      await tester.tap(_dock('Linhas'));
      await _settle(tester);
      await _tapKey(tester, 'catalog-line-001');
      // O chip Volta fica mais abaixo: tocar nele rola a lista e recolhe.
      await _tapKey(tester, _volta);
      final sheet = tester.getRect(find.byKey(const ValueKey('sheet')));
      final handle = tester.getRect(find.byKey(const ValueKey('sheet-handle')));
      final summary = tester.getRect(
        find.byKey(const ValueKey('sheet-summary')),
      );
      expect(
        handle.top,
        greaterThanOrEqualTo(sheet.top - 1),
        reason: '$handle $sheet',
      );
      expect(
        summary.bottom,
        lessThanOrEqualTo(sheet.bottom),
        reason: '$summary $sheet',
      );
    },
  );

  testWidgets('Ver no mapa de novo na mesma alternativa reenquadra', (
    tester,
  ) async {
    await _pump(tester, _Repository(routeName: null));
    await _tapKey(tester, 'dock-plan');
    await _tapKey(tester, 'planner-pick-origin');
    _map(tester).onStopTap!('1202');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-pick-destination');
    _map(tester).onStopTap!('1201');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'planner-search');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final first = _map(tester).network!.focus!;
    expect(first.bounds, isNotNull);
    final show = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('planner-show-'),
    );
    await tester.ensureVisible(show.first);
    await tester.pumpAndSettle();
    await tester.tap(show.first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final again = _map(tester).network!.focus!;
    expect(again.bounds, isNotNull);
    expect(again.serial, greaterThan(first.serial));
  });

  testWidgets('planejador: Tab do Inverter chega ao campo Destino', (
    tester,
  ) async {
    await _pump(tester, _OfflineRepository());
    await _tapKey(tester, 'dock-plan');
    await _tapKey(tester, 'planner-pick-origin');
    _map(tester).onStopTap!('1202');
    await tester.pumpAndSettle();
    final swap = find.byKey(const ValueKey('planner-swap'));
    await tester.ensureVisible(swap);
    await tester.pumpAndSettle();
    Focus.of(
      tester.element(find.descendant(of: swap, matching: find.byType(Icon))),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      focused == null
          ? null
          : find
                .ancestor(
                  of: find.byWidget(focused.widget),
                  matching: find.byKey(
                    const ValueKey('planner-input-destination'),
                  ),
                )
                .evaluate()
                .isNotEmpty,
      isTrue,
      reason: 'foco em ${focused?.widget}',
    );
  });

  testWidgets('terminal inferido: sem chegadas nem favorito, com aviso', (
    tester,
  ) async {
    final catalog = decodeCatalog(
      jsonEncode(
        fixtureCatalogMap(
          extraStops: [
            [
              'T-FICTICIO',
              'terminal',
              null,
              null,
              null,
              null,
              null,
              -16.69,
              -49.28,
              [],
              'T. Fictício',
              null,
            ],
          ],
        ),
      ),
    );
    await _pump(tester, _Repository(routeName: null), catalog: catalog);
    _map(tester).onStopTap!('T-FICTICIO');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('catalog-stop-facts-T-FICTICIO')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('hub-note-terminal')), findsOneWidget);
    expect(find.byKey(const ValueKey('catalog-see-arrivals')), findsNothing);
    expect(find.textContaining('inferido'), findsWidgets);
    // O id interno 'T-…' nunca aparece como se fosse código de ponto.
    expect(find.textContaining('T-FICTICIO'), findsNothing);
    expect(find.text('T. Fictício'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in [
    (const Size(320, 640), 1.0),
    (const Size(390, 844), 2.0),
    (const Size(1024, 1366), 1.3),
  ]) {
    testWidgets(
      'sem overflow: linha no mapa e Meu ônibus em ${size.width.toInt()} px a ${scale * 100}%',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(
          tester,
          _Repository(routeName: 'T. Fictício Norte / Centro Imaginário'),
          size: size,
        );
        await tester.tap(_dock('Linhas'));
        await _settle(tester);
        await _tapKey(tester, 'catalog-line-001');
        // Sequência, horários e marcas no detalhe da linha.
        await tester.ensureVisible(find.byKey(const ValueKey('timetable-001')));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        _map(tester).onStopTap!('00294');
        await _settle(tester);
        expect(tester.takeException(), isNull);
        // Planejador com resultado.
        await tester.tap(_dock('Pontos'));
        await _settle(tester);
        await _tapKey(tester, 'dock-plan');
        await _tapKey(tester, 'planner-pick-origin');
        _map(tester).onStopTap!('1202');
        await _settle(tester);
        await _tapKey(tester, 'planner-pick-destination');
        _map(tester).onStopTap!('1201');
        await _settle(tester);
        await _tapKey(tester, 'planner-search');
        await tester.ensureVisible(
          find.byKey(const ValueKey('planner-option-0')),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'dock-stop');
        await _startTracking(tester);
        await tester.tap(find.byKey(const ValueKey('tracking-bar-open')));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        context(tester).read<StopArrivalsCubit>().stopTracking();
      },
    );
  }
}

BuildContext context(WidgetTester tester) =>
    tester.element(find.byType(NavDock));

/// Etapa C: perto de mim, viagens salvas, compartilhar e busca tolerante.
void _stageCTests() {
  group('Etapa C', () {
    group('perto de mim', () {
      testWidgets('só pede a posição no toque; lista por distância e '
          'mostra você no mapa', (tester) async {
        final location = _FakeLocation.ok();
        await _pump(tester, _Repository(routeName: null), location: location);
        expect(location.calls, 0, reason: 'nada de pedir ao abrir o app');
        expect(find.text('Perto de mim'), findsOneWidget);

        await _tapKey(tester, 'nearby-locate');
        expect(location.calls, 1);
        expect(find.text('PERTO DE VOCÊ'), findsOneWidget);
        // 00294 fica a ~70 m; os outros pontos da fixture passam de 1 km.
        expect(find.byKey(const ValueKey('nearby-00294')), findsOneWidget);
        expect(find.byKey(const ValueKey('nearby-1201')), findsNothing);
        expect(find.textContaining('m em linha reta'), findsOneWidget);
        expect(_features(_map(tester).network!.me), hasLength(1));

        // Abrir o ponto mostra a prévia, como na busca.
        await _tapKey(tester, 'nearby-00294');
        expect(find.text('Ponto 00294'), findsWidgets);
        expect(_CountingMap.created, 1);
      });

      testWidgets('posição imprecisa avisa', (tester) async {
        await _pump(
          tester,
          _Repository(routeName: null),
          location: _FakeLocation.ok(accuracy: 900),
        );
        await _tapKey(tester, 'nearby-locate');
        expect(
          find.textContaining('Posição aproximada (± 900 m)'),
          findsOneWidget,
        );
      });

      for (final (problem, text, settings) in [
        (LocationProblem.denied, 'Sem permissão de localização', false),
        (LocationProblem.deniedForever, 'bloqueada para o BusãoGyn', true),
        (LocationProblem.serviceOff, 'está desligada', true),
        (LocationProblem.timeout, 'a tempo', false),
        (LocationProblem.unavailable, 'indisponível', false),
      ]) {
        testWidgets('falha ${problem.name}: explica, sem insistir', (
          tester,
        ) async {
          final location = _FakeLocation.failing(problem);
          await _pump(tester, _Repository(routeName: null), location: location);
          await _tapKey(tester, 'nearby-locate');
          expect(find.textContaining(text), findsOneWidget);
          await _settle(tester);
          expect(location.calls, 1, reason: 'sem novas tentativas sozinho');
          // Busca manual continua à vista.
          expect(find.byType(SearchHeader), findsOneWidget);
          expect(_features(_map(tester).network!.me), isEmpty);
          final button = find.byKey(const ValueKey('nearby-settings'));
          expect(button, settings ? findsOneWidget : findsNothing);
          if (settings) {
            await _tapKey(tester, 'nearby-settings');
            expect(location.settingsOpened, [problem]);
          }
        });
      }

      testWidgets('sem catálogo não há "Perto de mim"', (tester) async {
        final location = _FakeLocation.ok();
        await _pump(
          tester,
          _Repository(routeName: null),
          location: location,
          noCatalog: true,
        );
        expect(find.byKey(const ValueKey('nearby-locate')), findsNothing);
        expect(location.calls, 0);
      });
    });

    group('viagens salvas', () {
      Future<void> plan(WidgetTester tester) async {
        await _tapKey(tester, 'dock-plan');
        await _tapKey(tester, 'planner-pick-origin');
        _map(tester).onStopTap!('1202');
        await _settle(tester);
        await _tapKey(tester, 'planner-pick-destination');
        _map(tester).onStopTap!('1201');
        await _settle(tester);
      }

      testWidgets('salvar, abrir (recalcula), renomear e remover', (
        tester,
      ) async {
        final store = MemorySavedStopsStore();
        await _pump(
          tester,
          _Repository(routeName: null),
          savedStopsStore: store,
        );
        await plan(tester);
        await _tapKey(tester, 'planner-save');
        expect(find.text('Viagem salva em Salvos.'), findsOneWidget);
        expect(find.text('Viagem salva'), findsOneWidget);
        expect((await store.load()).data.trips.single.from, '1202');

        await _tapKey(tester, 'planner-clear');
        await tester.tap(_dock('Salvos'));
        await _settle(tester);
        const tile = 'saved-trip-1202-1201';
        expect(find.byKey(const ValueKey(tile)), findsOneWidget);

        // Abrir: vai para Planejar com o itinerário calculado agora.
        await _tapKey(tester, tile);
        expect(find.byKey(const ValueKey('planner-option-0')), findsOneWidget);

        await tester.tap(_dock('Salvos'));
        await _settle(tester);
        await _tapKey(tester, 'saved-trip-menu-1202-1201');
        await tester.tap(find.text('Renomear'));
        await _settle(tester);
        await tester.enterText(
          find.byKey(const ValueKey('trip-name-field')),
          'Trabalho',
        );
        await _tapKey(tester, 'trip-name-save');
        expect(find.text('Trabalho'), findsOneWidget);

        await _tapKey(tester, 'saved-trip-menu-1202-1201');
        await tester.tap(find.text('Remover'));
        await _settle(tester);
        expect(find.byKey(const ValueKey(tile)), findsNothing);
        expect((await store.load()).data.trips, isEmpty);
        expect(_CountingMap.created, 1);
      });

      testWidgets('ponto fora do catálogo: aviso, sem rota inventada', (
        tester,
      ) async {
        await _pump(
          tester,
          _Repository(routeName: null),
          savedStopsStore: MemorySavedStopsStore(
            initial: SavedStopsData(
              trips: [
                SavedTrip(from: '1201', to: '99999', at: DateTime.utc(2026)),
              ],
            ),
          ),
        );
        await tester.tap(_dock('Salvos'));
        await _settle(tester);
        const missing = 'Um ponto desta viagem não está no cadastro atual.';
        expect(find.text(missing), findsOneWidget);
        await _tapKey(tester, 'saved-trip-1201-99999');
        expect(find.text(missing), findsNWidgets(2));
        expect(find.byKey(const ValueKey('trip-planner')), findsNothing);
      });
    });

    group('compartilhar', () {
      late List<String> shared;
      final original = sharePlatform;
      setUp(() {
        shared = [];
        sharePlatform = (text, origin) async {
          // O iOS exige a área do botão tocado.
          expect(origin, isNotNull);
          expect(origin!.isEmpty, isFalse);
          shared.add(text);
        };
      });
      tearDown(() => sharePlatform = original);

      testWidgets('ponto, linha e viagem: só texto, com avisos', (
        tester,
      ) async {
        await _pump(tester, _Repository(routeName: null));
        final context = tester.element(find.byType(NavDock));
        await context.read<StopArrivalsCubit>().load('00294');
        await _settle(tester);
        await _tapKey(tester, 'share-stop');
        expect(shared.last, contains('Ponto de ônibus 00294'));
        expect(shared.last, contains('Rua Fictícia'));
        expect(shared.last, contains('não oficial'));

        await tester.tap(_dock('Linhas'));
        await _settle(tester);
        await _tapKey(tester, 'catalog-line-001');
        await _tapKey(tester, 'catalog-line-share');
        expect(shared.last, startsWith('Linha 001'));

        await _tapKey(tester, 'dock-plan');
        await _tapKey(tester, 'planner-pick-origin');
        _map(tester).onStopTap!('1202');
        await _settle(tester);
        await _tapKey(tester, 'planner-pick-destination');
        _map(tester).onStopTap!('1201');
        await _settle(tester);
        await _tapKey(tester, 'planner-search');
        await _tapKey(tester, 'planner-share');
        expect(shared.last, contains('(estimativa)'));
        expect(shared.last, contains('não é itinerário oficial'));
        expect(shared.last, isNot(contains('-16.')), reason: 'sem posição');
      });

      testWidgets('sem compartilhamento do sistema, copia e avisa', (
        tester,
      ) async {
        sharePlatform = (_, _) async => throw StateError('indisponível');
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await _pump(tester, _Repository(routeName: null));
        final context = tester.element(find.byType(NavDock));
        await context.read<StopArrivalsCubit>().load('00294');
        await _settle(tester);
        await _tapKey(tester, 'share-stop');
        expect(copied, contains('00294'));
        expect(find.text('Texto copiado para compartilhar.'), findsOneWidget);
      });

      testWidgets('cópia recusada pelo navegador: avisa sem erro', (
        tester,
      ) async {
        sharePlatform = (_, _) async => throw StateError('indisponível');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.setData'
              ? throw PlatformException(code: 'denied')
              : null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await _pump(tester, _Repository(routeName: null));
        final context = tester.element(find.byType(NavDock));
        await context.read<StopArrivalsCubit>().load('00294');
        await _settle(tester);
        await _tapKey(tester, 'share-stop');
        expect(tester.takeException(), isNull);
        expect(
          find.text(
            'Não foi possível compartilhar neste aparelho ou navegador.',
          ),
          findsOneWidget,
        );
      });
    });

    testWidgets('busca: sem acento e com um erro de digitação', (tester) async {
      await _pump(tester, _Repository(routeName: null));
      await tester.enterText(find.byType(TextField).first, 'praca civica');
      await _settle(tester);
      expect(find.byKey(const ValueKey('catalog-stop-1203')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('catalog-search-approximate')),
        findsNothing,
      );
      await tester.enterText(find.byType(TextField).first, 'fictcia');
      await _settle(tester);
      expect(find.byKey(const ValueKey('catalog-stop-00294')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('catalog-search-approximate')),
        findsOneWidget,
      );
    });
  });
}

/// Diretrizes de acessibilidade do Flutter (alvos de toque Android 48 dp e
/// iOS 44 pt, alvo tocável com rótulo, contraste de texto) nas telas
/// principais, nos dois temas.
void _accessibilityTests() {
  group('acessibilidade (diretrizes)', () {
    Future<void> check(WidgetTester tester, String where) async {
      // Todo botão tem a ação de toque e é focável: sem isso, leitor de tela
      // e Tab no Web (com a árvore de acessibilidade) não o alcançam.
      void visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.flagsCollection.isButton &&
            data.flagsCollection.isEnabled != ui.Tristate.isFalse &&
            !node.isInvisible) {
          final what = '$where: botão "${data.label}${data.tooltip}"';
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: what);
          expect(
            data.flagsCollection.isFocused,
            isNot(ui.Tristate.none),
            reason: '$what não é focável',
          );
        }
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.getSemantics(find.byType(BusaoGynApp)));
      for (final guideline in [
        androidTapTargetGuideline,
        iOSTapTargetGuideline,
        labeledTapTargetGuideline,
        textContrastGuideline,
      ]) {
        final result = await guideline.evaluate(tester);
        expect(result.passed, isTrue, reason: '$where: ${result.reason}');
      }
    }

    testWidgets('produção (sem catálogo): Pontos, Linhas e Salvos', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, _Repository(routeName: null), noCatalog: true);
      await check(tester, 'Pontos');
      final context = tester.element(find.byType(NavDock));
      await context.read<StopArrivalsCubit>().load('00294');
      await _settle(tester);
      await check(tester, 'chegadas');
      for (final tab in ['Linhas', 'Salvos']) {
        await tester.tap(_dock(tab));
        await _settle(tester);
        await check(tester, tab);
      }
      semantics.dispose();
    });

    testWidgets('leitor de tela: Ida/Volta mostram o trajeto (não voltam)', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, _Repository(routeName: null));
      await tester.tap(_dock('Linhas'));
      await _settle(tester);
      await _tapKey(tester, 'catalog-line-001');
      await tester.ensureVisible(find.byKey(const ValueKey(_volta)));
      await _settle(tester);
      tester.semantics.tap(
        find.semantics.byLabel(
          RegExp(r'^Mostrar no mapa o trajeto .*, Volta$'),
        ),
      );
      await _settle(tester);
      final active = _features(
        _map(tester).network!.route,
      ).where((f) => f['properties']['active'] == true);
      expect(active.single['properties']['dir'], 'v');
      expect(find.byKey(const ValueKey('catalog-line-detail-001')), findsOne);
      semantics.dispose();
    });

    testWidgets('teclado: Tab chega ao dock, o nó fica focado e Enter abre', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, _Repository(routeName: null));
      var reached = false;
      for (var i = 0; i < 20 && !reached; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final node = find.semantics.byLabel('Salvos').evaluate().single;
        reached = node.flagsCollection.isFocused == ui.Tristate.isTrue;
      }
      expect(reached, isTrue, reason: 'o nó de Salvos reflete o foco');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(find.text('Favoritos e recentes'), findsOneWidget);
      semantics.dispose();
    });

    for (final dark in [false, true]) {
      testWidgets('telas principais (${dark ? 'escuro' : 'claro'})', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        tester.platformDispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await _pump(tester, _Repository(routeName: null));
        await check(tester, 'Pontos');
        await _tapKey(tester, 'nearby-locate');
        await check(tester, 'Perto de mim');

        final context = tester.element(find.byType(NavDock));
        await context.read<StopArrivalsCubit>().load('00294');
        await _settle(tester);
        await check(tester, 'chegadas');

        await tester.tap(_dock('Linhas'));
        await _settle(tester);
        await check(tester, 'Linhas');
        await _tapKey(tester, 'catalog-line-001');
        await check(tester, 'linha aberta');

        await _tapKey(tester, 'dock-plan');
        await _tapKey(tester, 'planner-pick-origin');
        _map(tester).onStopTap!('1202');
        await _settle(tester);
        await _tapKey(tester, 'planner-pick-destination');
        _map(tester).onStopTap!('1201');
        await _settle(tester);
        await _tapKey(tester, 'planner-search');
        await check(tester, 'Planejar');
        // Regressão: com o cartão inteiro à vista (linhas de ponto e "No
        // mapa" incluídos) os alvos de toque ficam em ≥ 48 dp e todo botão
        // tem ação de toque.
        await tester.ensureVisible(find.byKey(const ValueKey('planner-share')));
        await _settle(tester);
        await check(tester, 'Planejar, alternativa inteira');

        await tester.tap(_dock('Salvos'));
        await _settle(tester);
        await check(tester, 'Salvos');

        await tester.tap(_dock('Pontos'));
        await _settle(tester);
        await _startTracking(tester);
        await check(tester, 'acompanhando');
        context.read<StopArrivalsCubit>().stopTracking();
        await _settle(tester);
        semantics.dispose();
      });
    }
  });
}

/// Polling do acompanhamento conforme o ciclo de vida: continua com a janela
/// sem foco (ainda visível), para com o app/aba oculto e retoma uma vez ao
/// voltar, sem consultas duplicadas.
void _lifecycleTests() {
  testWidgets('ciclo de vida: inativo continua, oculto pausa, volta retoma', (
    tester,
  ) async {
    final repo = _Repository(routeName: null);
    var now = _now;
    // Relógio que anda junto com o tempo simulado do teste.
    Future<void> wait(Duration d) async {
      now = now.add(d);
      await tester.pump(d);
    }

    await _pump(tester, repo, clock: () => now);
    await _startTracking(tester);
    final binding = tester.binding;

    var before = repo._calls;
    await wait(const Duration(seconds: 31));
    expect(repo._calls - before, 2, reason: 'visível: a cada 15 s');

    // Web: outra janela em foco; celular: central de controle.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    before = repo._calls;
    await wait(const Duration(seconds: 31));
    expect(repo._calls - before, 2, reason: 'inativo ainda está à vista');

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    before = repo._calls;
    await wait(const Duration(minutes: 3));
    expect(repo._calls - before, 0, reason: 'oculto: nada de rede');

    before = repo._calls;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await wait(const Duration(milliseconds: 100));
    expect(repo._calls - before, 1, reason: 'volta: uma consulta na hora');
    await wait(const Duration(seconds: 16));
    expect(repo._calls - before, 2, reason: 'e segue a cada 15 s');
    expect(find.byKey(const ValueKey('tracking-bar')), findsOneWidget);

    context(tester).read<StopArrivalsCubit>().stopTracking();
    await _settle(tester);
  });
}
