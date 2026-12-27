import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/xboard/update/fork_update_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'migrates the upstream update settings once and keeps them separate',
    () async {
      SharedPreferences.setMockInitialValues({});
      final initial = Config.realFromJson(null).copyWith(
        appSettingProps: const AppSettingProps(
          autoCheckUpdate: false,
          updateChannel: UpdateChannel.pre,
        ),
      );

      await prepareForkUpdateSettings(initial);

      expect(currentForkUpdateSettings.autoCheck, isFalse);
      expect(currentForkUpdateSettings.channel, UpdateChannel.pre);

      await prepareForkUpdateSettings(
        Config.realFromJson(null).copyWith(
          appSettingProps: const AppSettingProps(
            autoCheckUpdate: true,
            updateChannel: UpdateChannel.stable,
          ),
        ),
      );
      expect(currentForkUpdateSettings.autoCheck, isFalse);
      expect(currentForkUpdateSettings.channel, UpdateChannel.pre);
    },
  );

  test(
    'the fork toggle persists without relying on upstream auto checks',
    () async {
      SharedPreferences.setMockInitialValues({});
      await prepareForkUpdateSettings(Config.realFromJson(null));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.listen(
        forkUpdateSettingsProvider,
        (_, _) {},
        fireImmediately: true,
      );

      await container
          .read(forkUpdateSettingsProvider.notifier)
          .setAutoCheck(false);
      await container
          .read(forkUpdateSettingsProvider.notifier)
          .setChannel(UpdateChannel.pre);

      expect(container.read(forkUpdateSettingsProvider).autoCheck, isFalse);
      expect(
        container.read(forkUpdateSettingsProvider).channel,
        UpdateChannel.pre,
      );
    },
  );

  test('the upstream update action stays off while the fork action runs', () {
    final config = Config.realFromJson(null).copyWith(
      appSettingProps: const AppSettingProps(
        autoCheckUpdate: true,
        updateChannel: UpdateChannel.pre,
      ),
    );

    final updated = disableUpstreamUpdateCheck(config);

    expect(updated.appSettingProps.autoCheckUpdate, isFalse);
    expect(updated.appSettingProps.updateChannel, UpdateChannel.pre);
  });
}
