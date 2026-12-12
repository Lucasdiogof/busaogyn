import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Onde a conclusão do onboarding fica guardada entre aberturas do app.
abstract interface class OnboardingStore {
  bool get completed;
  Future<void> markCompleted();
}

class MemoryOnboardingStore implements OnboardingStore {
  MemoryOnboardingStore({this.completed = false});

  @override
  bool completed;

  @override
  Future<void> markCompleted() async => completed = true;
}

class SharedPreferencesOnboardingStore implements OnboardingStore {
  SharedPreferencesOnboardingStore(this._preferences);

  /// O sufixo permite reapresentar o onboarding numa versão futura.
  static const _key = 'onboarding_completed_v1';

  final SharedPreferences _preferences;

  @override
  bool get completed => _preferences.getBool(_key) ?? false;

  @override
  Future<void> markCompleted() => _preferences.setBool(_key, true);
}

/// `true` = o onboarding já foi concluído (ou pulado) e não reaparece sozinho.
/// Sem store (testes, embeds) fica `true`: o onboarding é opt-in do bootstrap.
class OnboardingCubit extends Cubit<bool> {
  OnboardingCubit(this._store) : super(_store?.completed ?? true);

  final OnboardingStore? _store;

  Future<void> complete() async {
    if (state) return;
    emit(true);
    try {
      await _store?.markCompleted();
    } catch (_) {
      // Sem persistência, vale até fechar o app.
    }
  }
}
