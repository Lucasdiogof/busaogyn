import 'package:busaogyn/src/app.dart';
import 'package:busaogyn/src/core/settings/onboarding_cubit.dart';
import 'package:busaogyn/src/features/transit/domain/entities/arrival.dart';
import 'package:busaogyn/src/features/transit/domain/entities/tracked_vehicle.dart';
import 'package:busaogyn/src/features/transit/domain/models/transit_snapshot.dart';
import 'package:busaogyn/src/features/transit/domain/repositories/transit_repository.dart';
import 'package:busaogyn/src/features/transit/presentation/widgets/tracked_vehicle_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/tooltip_finder.dart';

final _now = DateTime(2026, 12, 12, 10);

TransitSnapshot<T> _snap<T>(T d) =>
    TransitSnapshot(data: d, fetchedAt: _now, stale: false, ageSeconds: 0);

class _Repo implements TransitRepository {
  @override
  Future<TransitSnapshot<List<ArrivalGroup>>> getArrivals(String s) async =>
      _snap(const <ArrivalGroup>[]);

  @override
  Future<TransitSnapshot<TrackedVehicle?>> getVehiclePosition({
    required String vehicleNumber,
    required String stopId,
  }) async => _snap<TrackedVehicle?>(null);
}

var _maps = 0;

Widget _map(BuildContext context, MapSurfaceParams params) {
  _maps++;
  return const ColoredBox(color: Colors.grey, child: SizedBox.expand());
}

Future<void> _pump(
  WidgetTester tester, {
  OnboardingStore? store,
  Locale locale = const Locale('pt'),
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = const Size(430, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  _maps = 0;
  if (disableAnimations) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(
    BusaoGynApp(
      repository: _Repo(),
      locale: locale,
      onboardingStore: store,
      trackingRefreshInterval: null,
      arrivalsRefreshInterval: null,
      secondaryRefreshInterval: null,
      mapBuilder: _map,
      clock: () => _now,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  test('store em memória e SharedPreferences guardam a conclusão', () async {
    final memory = MemoryOnboardingStore();
    expect(memory.completed, isFalse);
    await memory.markCompleted();
    expect(memory.completed, isTrue);

    SharedPreferences.setMockInitialValues({});
    final store = SharedPreferencesOnboardingStore(
      await SharedPreferences.getInstance(),
    );
    expect(store.completed, isFalse);
    await store.markCompleted();
    expect(store.completed, isTrue);
  });

  test('sem store não há onboarding; falha de gravação não derruba', () async {
    expect(OnboardingCubit(null).state, isTrue);
    final cubit = OnboardingCubit(_FailingStore());
    expect(cubit.state, isFalse);
    await cubit.complete();
    expect(cubit.state, isTrue);
  });

  testWidgets('primeira abertura: 3 telas, Próximo e Voltar', (tester) async {
    await _pump(tester, store: MemoryOnboardingStore());
    expect(find.text('Seu ônibus, em tempo real'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('onboarding-back')).hitTestable(),
      findsNothing,
    );
    expect(_maps, 0, reason: 'o mapa não nasce antes do fim');

    await _tapKey(tester, 'onboarding-next');
    expect(find.text('Descubra como chegar'), findsOneWidget);
    // Produção (sem catálogo): não anuncia o planejador.
    expect(find.textContaining('baldeações'), findsNothing);
    expect(find.textContaining('Busque pontos'), findsOneWidget);

    await _tapKey(tester, 'onboarding-back');
    expect(find.text('Seu ônibus, em tempo real'), findsOneWidget);

    await _tapKey(tester, 'onboarding-next');
    await _tapKey(tester, 'onboarding-next');
    expect(find.text('Sua cidade, seus caminhos'), findsOneWidget);
    expect(find.text('Começar'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('onboarding-skip')).hitTestable(),
      findsNothing,
    );
  });

  testWidgets('Começar conclui, persiste e cria o mapa uma única vez', (
    tester,
  ) async {
    final store = MemoryOnboardingStore();
    await _pump(tester, store: store);
    await _tapKey(tester, 'onboarding-next');
    await _tapKey(tester, 'onboarding-next');
    await _tapKey(tester, 'onboarding-next');
    expect(find.byKey(const ValueKey('onboarding')), findsNothing);
    expect(store.completed, isTrue);
    expect(_maps, greaterThan(0));
    final created = _maps;
    await tester.pumpAndSettle();
    expect(_maps, created);
  });

  testWidgets('Pular conclui', (tester) async {
    final store = MemoryOnboardingStore();
    await _pump(tester, store: store);
    await _tapKey(tester, 'onboarding-skip');
    expect(store.completed, isTrue);
    expect(find.byKey(const ValueKey('onboarding')), findsNothing);
  });

  testWidgets('não reaparece quando já concluído', (tester) async {
    await _pump(tester, store: MemoryOnboardingStore(completed: true));
    expect(find.byKey(const ValueKey('onboarding')), findsNothing);
  });

  testWidgets('sem store o app abre direto (testes existentes)', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey('onboarding')), findsNothing);
  });

  testWidgets('pode ser revisto em Ajustes sem alterar o estado salvo', (
    tester,
  ) async {
    final store = MemoryOnboardingStore(completed: true);
    await _pump(tester, store: store);
    await tester.tap(find.byTip('Ajustes'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-onboarding')),
    );
    await _tapKey(tester, 'settings-onboarding');
    expect(find.byKey(const ValueKey('onboarding')), findsOneWidget);
    await _tapKey(tester, 'onboarding-skip');
    expect(find.byKey(const ValueKey('onboarding')), findsNothing);
    expect(store.completed, isTrue);
  });

  for (final (locale, title, next) in [
    (const Locale('en'), 'Your bus, in real time', 'Next'),
    (const Locale('es'), 'Tu autobús, en tiempo real', 'Siguiente'),
  ]) {
    testWidgets('idioma ${locale.languageCode}', (tester) async {
      await _pump(tester, store: MemoryOnboardingStore(), locale: locale);
      expect(find.text(title), findsOneWidget);
      expect(find.text(next), findsOneWidget);
    });
  }

  testWidgets('semântica: título, indicador de página e movimento reduzido', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      store: MemoryOnboardingStore(),
      disableAnimations: true,
    );
    expect(find.bySemanticsLabel('Página 1 de 3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pump(); // sem animação: troca de página imediata
    expect(find.text('Descubra como chegar'), findsOneWidget);
    expect(find.bySemanticsLabel('Página 2 de 3'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('fonte grande e tela pequena sem overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      BusaoGynApp(
        repository: _Repo(),
        onboardingStore: MemoryOnboardingStore(),
        mapBuilder: _map,
        clock: () => _now,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _FailingStore implements OnboardingStore {
  @override
  bool get completed => false;

  @override
  Future<void> markCompleted() async => throw Exception('sem disco');
}
