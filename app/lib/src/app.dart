import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'core/l10n/l10n.dart';
import 'core/location/location_service.dart';
import 'core/settings/onboarding_cubit.dart';
import 'core/settings/theme_mode_cubit.dart';
import 'core/theme/app_theme.dart';
import 'features/catalog/domain/transit_catalog.dart';
import 'features/catalog/presentation/catalog_access.dart';
import 'features/onboarding/presentation/onboarding_page.dart';
import 'features/saved_stops/data/memory_saved_stops_store.dart';
import 'features/saved_stops/domain/saved_stops_store.dart';
import 'features/saved_stops/presentation/cubit/favorite_arrivals_cubit.dart';
import 'features/saved_stops/presentation/cubit/saved_stops_cubit.dart';
import 'features/transit/domain/repositories/transit_repository.dart';
import 'features/transit/presentation/cubit/map_vehicles_cubit.dart';
import 'features/transit/presentation/cubit/stop_arrivals_cubit.dart';
import 'features/transit/presentation/pages/stop_arrivals_page.dart';
import 'features/transit/presentation/widgets/tracked_vehicle_map.dart';

class BusaoGynApp extends StatelessWidget {
  const BusaoGynApp({
    required this.repository,
    this.trackingRefreshInterval = const Duration(seconds: 15),
    this.arrivalsRefreshInterval = const Duration(seconds: 30),
    this.secondaryRefreshInterval = const Duration(seconds: 30),
    this.mapBuilder,
    this.clock,
    this.themeStore,
    this.savedStopsStore,
    this.onboardingStore,
    this.locale,
    this.catalog,
    this.locationService = const DeviceLocationService(),
    super.key,
  });

  /// Posição atual para "Perto de mim" (só com catálogo).
  final LocationService locationService;

  final TransitRepository repository;
  final Duration? trackingRefreshInterval;

  /// Atualização automática das chegadas com a aba Chegadas à vista; `null`
  /// desliga.
  final Duration? arrivalsRefreshInterval;

  /// Atualização dos outros ônibus do ponto; `null` desliga o timer.
  final Duration? secondaryRefreshInterval;
  final VehicleMapBuilder? mapBuilder;
  final DateTime Function()? clock;

  /// Sem store, o tema começa em "Sistema" e não é persistido.
  final ThemePreferenceStore? themeStore;

  /// Onde a conclusão do onboarding fica. `null` = sem onboarding (testes).
  final OnboardingStore? onboardingStore;

  /// Onde favoritos e recentes ficam. Sem store, ficam
  /// em memória.
  final SavedStopsStore? savedStopsStore;

  /// Força o idioma (pt, en ou es). Sem ele vale o do aparelho, com
  /// português quando o do aparelho não é atendido.
  final Locale? locale;

  /// Catálogo oficial de linhas e pontos. `null` = desligado (produção):
  /// telas e busca ficam exatamente como antes.
  final TransitCatalog? catalog;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TransitRepository>.value(value: repository),
        RepositoryProvider<CatalogAccess>.value(value: CatalogAccess(catalog)),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (_) =>
                ThemeModeCubit(themeStore ?? MemoryThemePreferenceStore()),
          ),
          BlocProvider(create: (_) => OnboardingCubit(onboardingStore)),
          BlocProvider(
            create: (_) => StopArrivalsCubit(
              repository,
              trackingRefreshInterval: trackingRefreshInterval,
              arrivalsRefreshInterval: arrivalsRefreshInterval,
              clock: clock,
            ),
          ),
          // Criado só quando a navegação v2 o pede (lazy): sem a flag, nada é
          // lido nem gravado.
          BlocProvider(
            create: (_) => SavedStopsCubit(
              savedStopsStore ?? MemorySavedStopsStore(),
              clock: clock,
            ),
          ),
          BlocProvider(
            create: (_) => FavoriteArrivalsCubit(repository, clock: clock),
          ),
          BlocProvider(
            create: (_) => MapVehiclesCubit(
              repository,
              refreshInterval: secondaryRefreshInterval,
              clock: clock,
            ),
          ),
        ],
        child: BlocBuilder<ThemeModeCubit, ThemeMode>(
          builder: (context, themeMode) => MaterialApp(
            title: 'BusãoGyn',
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            localeListResolutionCallback: (locales, supported) =>
                resolveAppLocale(locales?.firstOrNull),
            // Os textos de formatadores e cubits vêm do idioma global; trocar
            // de idioma recria a árvore para que todos sejam relidos.
            builder: (context, child) {
              final locale = Localizations.localeOf(context);
              useLocale(locale);
              return KeyedSubtree(
                key: ValueKey(locale.languageCode),
                child: child!,
              );
            },
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: themeMode,
            // Só na primeira abertura: o mapa nasce depois do onboarding, uma vez.
            home: BlocBuilder<OnboardingCubit, bool>(
              builder: (context, done) => done
                  ? StopArrivalsPage(
                      mapBuilder: mapBuilder,
                      clock: clock,
                      locationService: locationService,
                    )
                  : OnboardingPage(
                      onFinish: context.read<OnboardingCubit>().complete,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
