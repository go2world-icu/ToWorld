import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/developer.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/xboard/core/core.dart' show Result;
import 'package:fl_clash/xboard/features/ios_shell/member_about.dart';
import 'package:fl_clash/xboard/features/ios_shell/member_health_tools.dart';
import 'package:fl_clash/xboard/features/ios_shell/member_service_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/core_mocks.dart';
import '../../helpers/probe_dtos.dart';
import '../support/xboard_support.dart';

void main() {
  late Directory home;
  setUpAll(() async {
    home = await Directory.systemTemp.createTemp('member-health-');
    await useAppPaths(home);
    await appPath.homeDirPath;
    globalState.appEnv = 'pre';
    globalState.packageInfo = PackageInfo(
      appName: appName,
      packageName: 'com.toworld',
      version: '0.9.7',
      buildNumber: '1',
    );
  });
  tearDownAll(() => home.delete(recursive: true));

  for (final ios in [true, false]) {
    testWidgets(
      'seven consecutive taps unlock developer tools persistently (iOS $ios)',
      (tester) async {
        final storage = FakeStorage();
        await pumpXboard(
          tester,
          const Column(
            children: [
              Expanded(child: MemberAboutPage()),
              MemberHealthTools(),
            ],
          ),
          overrides: xboardBaseOverrides(storage: storage, iosTunnel: ios),
        );
        final app = currentAppLocalizations;
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MemberAboutPage)),
        );
        final version = find.text(installedVersionLabel('0.9.7'));
        container
            .read(appSettingProvider.notifier)
            .update(
              (state) => state.copyWith(developerMode: !ios, openLogs: !ios),
            );
        await tester.pumpAndSettle();
        final initial = container.read(appSettingProvider);
        expect(find.text(app.requests), ios ? findsNothing : findsOneWidget);
        expect(find.text(app.developerMode), findsNothing);
        expect(find.text(app.logs), findsNothing);
        await tester.tap(version);
        await tester.pump(const Duration(seconds: 2));
        for (var i = 0; i < 6; i++) {
          await tester.tap(version);
        }
        await tester.pump();
        expect(
          find.text(app.trafficUsage),
          ios ? findsNothing : findsOneWidget,
        );
        expect(find.text(app.developerMode), findsNothing);
        expect(find.text(app.logs), findsNothing);
        await tester.tap(version);
        await tester.pumpAndSettle();
        expect(
          container.read(appSettingProvider).developerMode,
          initial.developerMode,
        );
        expect(container.read(appSettingProvider).openLogs, initial.openLogs);
        expect(find.text(app.developerMode), findsOneWidget);
        expect(find.text(app.logs), findsOneWidget);
        expect(find.text(app.requests), findsOneWidget);
        expect(find.text(app.trafficUsage), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await pumpXboard(
          tester,
          const MemberHealthTools(),
          overrides: xboardBaseOverrides(storage: storage, iosTunnel: ios),
        );
        expect(find.text(app.developerMode), findsOneWidget);
        expect(find.text(app.logs), findsOneWidget);
        expect(find.text(app.requests), findsOneWidget);
        expect(find.text(app.trafficUsage), findsOneWidget);
        for (final (label, page) in [
          (app.requests, RequestsView),
          (app.trafficUsage, UsageView),
          (app.developerMode, DeveloperView),
          (app.logs, LogsView),
        ]) {
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(page), findsOneWidget);
          globalState.navigatorKey.currentState!.pop();
          await tester.pumpAndSettle();
        }
      },
    );
  }

  testWidgets('a storage failure keeps developer tools locked', (tester) async {
    await pumpXboard(
      tester,
      const Column(
        children: [
          Expanded(child: MemberAboutPage()),
          MemberHealthTools(),
        ],
      ),
      overrides: xboardBaseOverrides(storage: _WriteFailureStorage()),
    );
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.text(installedVersionLabel('0.9.7')));
    }
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.developerMode), findsNothing);
    expect(find.text(currentAppLocalizations.logs), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the about logo does not unlock hidden developer tools', (
    tester,
  ) async {
    await pumpXboard(
      tester,
      const Column(
        children: [
          Expanded(child: MemberAboutPage()),
          MemberHealthTools(),
        ],
      ),
      overrides: xboardBaseOverrides(iosTunnel: true),
    );
    final logo = find.descendant(
      of: find.byType(MemberAboutPage),
      matching: find.byType(Image),
    );
    expect(logo, findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.tapAt(tester.getCenter(logo));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    final app = currentAppLocalizations;
    for (final label in [
      app.requests,
      app.trafficUsage,
      app.developerMode,
      app.logs,
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'service checks use the live route, handle failures and clear on disconnect',
    (tester) async {
      final mocks = coreMocks();
      final feed = StreamController<RouteStampDto>();
      addTearDown(feed.close);
      when(() => mocks.api.watchRoute()).thenAnswer((_) => feed.stream);
      final calls = <String>[];
      final pending = Completer<List<ServiceItem>>();
      stubCheckServices(mocks.api, (sweep) async {
        expect(sweep.proxy, isEmpty);
        final name = sweep.names.single;
        calls.add(name);
        if (calls.length == 1) return pending.future;
        if (name == 'github') throw StateError('no reply');
        return [serviceItem(name, status: 'blocked')];
      });
      await pumpXboard(
        tester,
        ListView(children: const [MemberServiceStatus()]),
        overrides: [
          ...xboardBaseOverrides(iosTunnel: false),
          coreHandlerProvider.overrideWithValue(mocks.controller),
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
          isStartProvider.overrideWithValue(true),
          initProvider.overrideWithBuild((_, _) => true),
          enabledServiceTargetsProvider.overrideWith(
            (_) => [ServiceTarget.google, ServiceTarget.github],
          ),
        ],
      );
      final app = currentAppLocalizations;
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MemberServiceStatus)),
      );
      expect(feed.hasListener, isTrue);
      expect(find.text('YouTube'), findsNothing);
      await tester.tap(find.text('Google'));
      await tester.pump();
      expect(calls, isEmpty);
      feed.add(const RouteStampDto(epoch: 1, version: 1, running: true));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(find.text('Google'));
      await tester.pumpAndSettle();
      expect(calls, ['google']);
      expect(find.text(app.loading), findsWidgets);
      pending.complete([serviceItem('google', delay: 43, region: 'JP')]);
      await tester.pumpAndSettle();
      expect(find.text('JP · 43 ms'), findsOneWidget);
      await tester.tap(find.text(app.serviceCheckAll));
      await tester.pumpAndSettle();
      expect(calls, ['google', 'google', 'github']);
      expect(find.text(app.serviceBlocked), findsOneWidget);
      expect(find.text(app.serviceFailed), findsOneWidget);
      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      await tester.pumpAndSettle();
      expect(find.text(app.servicePending), findsNWidgets(2));
      expect(feed.hasListener, isFalse);
    },
  );
}

class _WriteFailureStorage extends FakeStorage {
  @override
  Future<Result<bool>> setBool(String key, bool value) async =>
      throw StateError('write failed');
}
