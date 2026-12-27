import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken, ProgressCallback;
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/ios_shell/member_about.dart';
import 'package:fl_clash/xboard/update/fork_update_action.dart';
import 'package:fl_clash/xboard/update/fork_update_platform.dart';
import 'package:fl_clash/xboard/update/fork_update_service.dart';
import 'package:fl_clash/xboard/update/fork_update_settings.dart';
import 'package:fl_clash/xboard/update/fork_update_state.dart';
import 'package:fl_clash/xboard/update/update_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:prism_ui/prism_ui.dart' show TextButton;
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/app_paths.dart';
import '../support/xboard_support.dart';

class _FakeUpdateClient implements ForkUpdateClient {
  _FakeUpdateClient({this.release});

  ForkRelease? release;
  Object? error;
  var downloads = 0;

  @override
  Future<ForkRelease?> checkForUpdate({
    required UpdateChannel channel,
    required String installedVersion,
  }) async {
    if (error != null) throw error!;
    return release;
  }

  @override
  Future<String> downloadVerifiedRelease({
    required UpdateChannel channel,
    required String tag,
    required String name,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    downloads++;
    onReceiveProgress?.call(50, 100);
    final path = '$directory/$name';
    await File(path).writeAsString('package');
    return path;
  }

  @override
  Future<Uri> releaseLink(String tag) async {
    return Uri.parse('https://example.com/$tag');
  }
}

class _FakeUpdatePlatform implements ForkUpdatePlatform {
  var installs = 0;

  @override
  SelfUpdateAsset? get selfUpdateAsset => (
    os: ReleaseOs.android,
    arch: ReleaseArch.arm64,
    form: null,
    extension: 'apk',
  );

  @override
  Future<String> prepare(String path, String directory) async => path;

  @override
  Future<ForkInstallOutcome> install(ForkUpdateReady download) async {
    installs++;
    return ForkInstallOutcome.installed;
  }
}

Future<void> _settleUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late Directory home;

  setUpAll(() async {
    home = await Directory.systemTemp.createTemp('fork-update-widget-');
    await useAppPaths(home);
    globalState.appEnv = 'pre';
    globalState.packageInfo = PackageInfo(
      appName: appName,
      packageName: 'com.follow.clash',
      version: '0.9.7',
      buildNumber: '1',
    );
  });

  tearDownAll(() => home.delete(recursive: true));

  testWidgets('about page checks, downloads and installs through xboard', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final client = _FakeUpdateClient(
      release: const ForkRelease(tag: 'v0.9.8', body: '- Fix reconnect'),
    );
    final platform = _FakeUpdatePlatform();
    await pumpXboard(
      tester,
      const MemberAboutPage(),
      overrides: [
        ...xboardBaseOverrides(),
        forkUpdateServiceProvider.overrideWithValue(client),
        forkUpdatePlatformProvider.overrideWithValue(platform),
      ],
    );
    final l = currentAppLocalizations;

    await tester.tap(find.text(l.checkUpdate));
    await tester.pumpAndSettle();
    expect(find.text(l.discoverNewVersion), findsOneWidget);
    expect(find.textContaining('v0.9.8'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MemberAboutPage)),
    );

    await tester.tap(find.widgetWithText(TextButton, l.update));
    await _settleUntil(
      tester,
      () => container.read(forkUpdateActionProvider) is ForkUpdateReady,
    );
    expect(client.downloads, 1);
    expect(find.text(l.updateReady), findsOneWidget);
    expect(find.text(l.installUpdate), findsOneWidget);

    await tester.tap(find.text(l.installUpdate));
    await _settleUntil(
      tester,
      () => container.read(forkUpdateActionProvider) is ForkUpdateIdle,
    );
    expect(platform.installs, 1);
    expect(find.text(l.updateReady), findsNothing);
  });

  testWidgets('dismissing an automatic prompt stops future auto checks', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final client = _FakeUpdateClient(release: const ForkRelease(tag: 'v0.9.8'));
    final platform = _FakeUpdatePlatform();
    await pumpXboard(
      tester,
      const MemberAboutPage(),
      overrides: [
        ...xboardBaseOverrides(),
        forkUpdateServiceProvider.overrideWithValue(client),
        forkUpdatePlatformProvider.overrideWithValue(platform),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MemberAboutPage)),
    );
    final l = currentAppLocalizations;

    unawaited(container.read(forkUpdateActionProvider.notifier).check());
    await tester.pumpAndSettle();
    expect(find.text(l.noLongerRemind), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, l.noLongerRemind));
    await tester.pumpAndSettle();
    expect(container.read(forkUpdateSettingsProvider).autoCheck, isFalse);
    expect(container.read(forkUpdateActionProvider), isA<ForkUpdateIdle>());
    await container
        .read(forkUpdateSettingsProvider.notifier)
        .setAutoCheck(true);
  });
}
