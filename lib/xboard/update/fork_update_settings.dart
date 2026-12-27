import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _initializedKey = 'xboardUpdateSettingsInitialized';
const _autoCheckKey = 'xboardUpdateAutoCheck';
const _channelKey = 'xboardUpdateChannel';

class ForkUpdateSettings {
  const ForkUpdateSettings({
    this.autoCheck = true,
    this.channel = UpdateChannel.stable,
  });

  final bool autoCheck;
  final UpdateChannel channel;

  ForkUpdateSettings copyWith({bool? autoCheck, UpdateChannel? channel}) {
    return ForkUpdateSettings(
      autoCheck: autoCheck ?? this.autoCheck,
      channel: channel ?? this.channel,
    );
  }
}

var _currentSettings = const ForkUpdateSettings();

ForkUpdateSettings get currentForkUpdateSettings => _currentSettings;

Config disableUpstreamUpdateCheck(Config config) {
  if (!config.appSettingProps.autoCheckUpdate) return config;
  return config.copyWith(
    appSettingProps: config.appSettingProps.copyWith(autoCheckUpdate: false),
  );
}

Future<void> prepareForkUpdateSettings(Config config) async {
  try {
    final preferences = await SharedPreferences.getInstance();
    if (!(preferences.getBool(_initializedKey) ?? false)) {
      final initial = ForkUpdateSettings(
        autoCheck: config.appSettingProps.autoCheckUpdate,
        channel: config.appSettingProps.updateChannel,
      );
      _currentSettings = initial;
      await preferences.setBool(_initializedKey, true);
      await preferences.setBool(_autoCheckKey, initial.autoCheck);
      await preferences.setString(_channelKey, initial.channel.name);
      return;
    }
    final channelName = preferences.getString(_channelKey);
    _currentSettings = ForkUpdateSettings(
      autoCheck: preferences.getBool(_autoCheckKey) ?? true,
      channel: UpdateChannel.values.firstWhere(
        (channel) => channel.name == channelName,
        orElse: () => UpdateChannel.stable,
      ),
    );
  } catch (error) {
    commonPrint.log(
      'Loading fork update settings failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }
}

class ForkUpdateSettingsNotifier extends Notifier<ForkUpdateSettings> {
  @override
  ForkUpdateSettings build() => currentForkUpdateSettings;

  Future<void> setAutoCheck(bool value) async {
    _currentSettings = state.copyWith(autoCheck: value);
    state = _currentSettings;
    await _persist((preferences) => preferences.setBool(_autoCheckKey, value));
  }

  Future<void> setChannel(UpdateChannel value) async {
    _currentSettings = state.copyWith(channel: value);
    state = _currentSettings;
    await _persist(
      (preferences) => preferences.setString(_channelKey, value.name),
    );
  }

  Future<void> _persist(
    Future<bool> Function(SharedPreferences preferences) write,
  ) async {
    try {
      await write(await SharedPreferences.getInstance());
    } catch (error) {
      commonPrint.log(
        'Saving fork update settings failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }
}

final forkUpdateSettingsProvider =
    NotifierProvider<ForkUpdateSettingsNotifier, ForkUpdateSettings>(
      ForkUpdateSettingsNotifier.new,
    );
