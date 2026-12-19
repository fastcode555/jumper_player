import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/name_clean_config.dart';
import 'package:jump_player/infra/config/preferences_config_store.dart';

final configStoreProvider =
    Provider<PreferencesConfigStore>((ref) => PreferencesConfigStore());

class NameCleanConfigController extends StateNotifier<NameCleanConfig> {
  NameCleanConfigController(this._store) : super(NameCleanConfig.defaults) {
    ready = _load();
  }

  final PreferencesConfigStore _store;

  /// Completes once the persisted config has been loaded into [state].
  late final Future<void> ready;

  Future<void> _load() async {
    final loaded = await _store.load();
    if (mounted) state = loaded;
  }

  Future<void> save(NameCleanConfig config) async {
    state = config;
    await _store.save(config);
  }
}

final nameCleanConfigProvider =
    StateNotifierProvider<NameCleanConfigController, NameCleanConfig>((ref) {
  return NameCleanConfigController(ref.watch(configStoreProvider));
});
