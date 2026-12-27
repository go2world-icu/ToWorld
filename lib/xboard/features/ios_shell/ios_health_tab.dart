import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/l10n_labels.dart';
import 'package:fl_clash/core/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/xboard/features/auth/providers/xboard_user_provider.dart';
import 'package:fl_clash/xboard/features/profile/models/import_models.dart';
import 'package:fl_clash/xboard/features/profile/providers/profile_import_provider.dart';
import 'package:fl_clash/xboard/l10n/xboard_strings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'ios_managed_connection.dart';
import 'ios_member_strings.dart';
import 'member_connection.dart';
import 'member_health_tools.dart';
import 'member_layout.dart';
import 'member_service_status.dart';

typedef _HealthResult = ({
  bool channelReady,
  bool? tunnelReady,
  IpInfo? exit,
  int? delay,
});

class IosHealthTab extends ConsumerStatefulWidget {
  const IosHealthTab({super.key});

  @override
  ConsumerState<IosHealthTab> createState() => _IosHealthTabState();
}

class _IosHealthTabState extends ConsumerState<IosHealthTab> {
  bool _checking = false;
  int _revision = 0;
  final _outcome = ValueNotifier<_HealthResult?>(null);
  _HealthResult? get _result => _outcome.value;

  @override
  void dispose() {
    _outcome.dispose();
    super.dispose();
  }

  void _resetResult() {
    if (!_checking && _result == null) return;
    _revision++;
    setState(() {
      _checking = false;
      _outcome.value = null;
    });
  }

  Future<void> _check() async {
    if (_checking) return;
    final line = ref.read(iosSelectedLineProvider);
    final revision = ++_revision;
    setState(() {
      _checking = true;
      _outcome.value = null;
    });
    var channelReady = false;
    bool? tunnelReady;
    IpInfo? exit;
    int? delay;
    try {
      final health = await ref.refresh(memberCoreHealthProvider.future);
      channelReady = health.channelReady;
      if (!channelReady || !mounted || revision != _revision) return;
      tunnelReady = health.coreReady;
      if (tunnelReady && line != null && mounted && revision == _revision) {
        final reply = await lookupOutboundIp(
          ref.read(coreHandlerProvider),
          line,
        );
        final candidate = parseOutboundIp(reply);
        if (candidate != null &&
            InternetAddress.tryParse(candidate.ip) != null &&
            RegExp(r'^[A-Z]{2}$').hasMatch(candidate.countryCode)) {
          exit = candidate;
          delay = reply.delay > 0 ? reply.delay : null;
        }
      }
    } catch (_) {
      exit = null;
    } finally {
      if (mounted && revision == _revision) {
        setState(() {
          _checking = false;
          _outcome.value = (
            channelReady: channelReady,
            tunnelReady: tunnelReady,
            exit: exit,
            delay: delay,
          );
        });
      }
    }
  }

  Widget _exitSection(
    String? line,
    String exitStatus,
    String responseTime,
    String action,
    bool canCheck,
  ) {
    final strings = context.iosMemberStrings;
    final exit = _result?.exit;
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    final labels = xboardStringsForLocale(
      Localizations.localeOf(context).toString(),
    );

    return Card(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      strings.exitVerification,
                      style: AppTextStyle.headline.of(context),
                    ),
                  ),
                  IconButton(
                    tooltip: strings.connectionChecklist,
                    icon: const GlyphIcon(AppGlyphs.info, size: 20),
                    onPressed: () => dialogs.showCommonDialog<void>(
                      context: context,
                      child: ValueListenableBuilder(
                        valueListenable: _outcome,
                        builder: (_, result, _) => _ConnectionChecks(result),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (exitStatus.isNotEmpty) ...[
                    Flexible(
                      child: Text(
                        exitStatus,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              color: exit != null
                                  ? context.colorScheme.success
                                  : _result != null
                                  ? context.colorScheme.error
                                  : context.colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    flex: 2,
                    child: TonalButton(
                      label: action,
                      onPressed: canCheck ? _check : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          _Values(
            values: [
              (strings.currentLine, line ?? '—'),
              (
                labels.routeMode,
                switch (mode) {
                  Mode.global => labels.globalMode,
                  Mode.rule => labels.ruleMode,
                  Mode.direct => labels.directMode,
                },
              ),
              (context.iosMemberStrings.exitRegion, exit?.countryCode ?? '—'),
              (context.iosMemberStrings.exitIp, exit?.ip ?? '—'),
              (strings.responseTime, responseTime),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.iosMemberStrings;
    ref.listen(memberConnectionStatusProvider, (_, _) => _resetResult());
    ref.listen(iosSelectedLineProvider, (_, _) => _resetResult());
    ref.listen(currentProfileIdProvider, (_, _) => _resetResult());
    ref.listen(
      routeTrackerProvider.select(
        (route) => (route.coreEpoch, route.routeVersion, route.hostEpoch),
      ),
      (_, _) => _resetResult(),
    );
    final status = ref.watch(memberConnectionStatusProvider);
    final isIos = ref.watch(memberUsesIosTunnelProvider);
    final connected = status == 'connected';
    final canCheck = connected && !_checking;
    final line = ref.watch(iosSelectedLineProvider);
    final result = _result;
    final exit = result?.exit;
    final exitStatus = switch (result) {
      _ when _checking || !connected => '',
      _ when line == null => strings.selectLineToCheck,
      null => strings.notChecked,
      _ when !result.channelReady =>
        isIos ? strings.extensionUnavailable : strings.coreUnavailable,
      _ when result.tunnelReady != true =>
        isIos ? strings.tunnelUnavailable : strings.coreUnavailable,
      _ when exit == null => strings.exitFailed,
      _ => strings.passed,
    };
    final action = _checking
        ? xboardL10n.checking
        : !connected
        ? isIos
              ? strings.connectFirst
              : strings.connect
        : result == null
        ? strings.checkConnection
        : strings.recheckConnection;
    final responseTime = result?.delay == null ? '—' : '${result!.delay} ms';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      children: [
        MemberColumns(
          primary: [
            _exitSection(
              line,
              exitStatus,
              responseTime,
              action,
              canCheck && line != null,
            ),
            const MemberHealthTools(),
          ],
          secondary: const [MemberServiceStatus()],
        ),
      ],
    );
  }
}

class _ConnectionChecks extends ConsumerWidget {
  const _ConnectionChecks(this.result);
  final _HealthResult? result;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = context.appLocalizations;
    final strings = context.iosMemberStrings;
    final status = ref.watch(memberConnectionStatusProvider);
    final connected = status == 'connected';
    final isIos = ref.watch(memberUsesIosTunnelProvider);
    final tunnelStatus = switch (status) {
      'connected' => app.connected,
      'connecting' || 'reasserting' => app.connecting,
      'disconnecting' => strings.disconnecting,
      _ => strings.notConnected,
    };
    final channel = switch (result?.channelReady) {
      true => strings.reachable,
      false => isIos ? strings.extensionUnavailable : strings.coreUnavailable,
      null => connected ? strings.notChecked : strings.waitingForConnection,
    };
    final core = switch (result?.tunnelReady) {
      true => strings.ready,
      false => strings.coreUnavailable,
      null => connected ? strings.notChecked : strings.waitingForConnection,
    };
    final checks = [
      (isIos ? strings.vpnTunnel : app.connection, tunnelStatus),
      if (isIos) (strings.extensionChannel, channel),
      (strings.coreStartup, core),
    ];
    final active = hasActiveIosPlan(
      ref.watch(subscriptionInfoProvider),
      ref.watch(userInfoProvider),
    );
    final profile = ref.watch(iosManagedProfileProvider);
    final (syncing, accountSyncFailed) = ref.watch(
      xboardUserProvider.select(
        (state) => (state.isLoading, state.membershipRefreshFailed),
      ),
    );
    final (importing, failed, errorType) = ref.watch(
      profileImportProvider.select(
        (state) => (
          state.isImporting,
          state.status == ImportStatus.failed,
          state.lastResult?.errorType,
        ),
      ),
    );
    final configuration = switch (errorType) {
      _ when importing || profile.isLoading => app.loading,
      ImportErrorType.networkError ||
      ImportErrorType.downloadError when failed => strings.configDownloadFailed,
      ImportErrorType.validationError when failed =>
        strings.configValidationFailed,
      ImportErrorType.storageError when failed => strings.configSaveFailed,
      _ when failed || profile.hasError => strings.configSyncFailed,
      _ when profile.asData?.value != null => strings.synced,
      _ => strings.needsSync,
    };
    final warnings = ref.watch(liveConfigWarningsProvider);
    final faults = ref.watch(serviceFaultsProvider);
    final hasFault = connected && faults.isNotEmpty;

    return AlertDialog(
      title: strings.connectionChecklist,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(app.close),
        ),
      ],
      child: _Values(
        values: [
          (
            strings.accountAndPlan,
            syncing
                ? app.loading
                : accountSyncFailed
                ? strings.accountSyncFailed
                : active
                ? strings.valid
                : xboardL10n.subscriptionNoSubscription,
          ),
          (strings.configuration, configuration),
          ...checks,
          if (warnings.isNotEmpty)
            (app.configWarnings, warnings.length.toString()),
          if (hasFault)
            for (final fault in faults)
              (
                app.serviceFaults,
                '${fault.serviceLabel} · ${fault.reasonLabel}',
              ),
        ],
      ),
    );
  }
}

class _Values extends StatelessWidget {
  const _Values({required this.values});

  final List<(String, String)> values;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, (label, value)) in values.indexed) ...[
          if (index > 0) const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
