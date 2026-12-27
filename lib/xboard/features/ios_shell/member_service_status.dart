import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/service_probe.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:prism_ui/prism_ui.dart';

import 'member_connection.dart';

String _statusLabel(BuildContext context, ServiceProbeStatus status) {
  final l = context.appLocalizations;
  return switch (status) {
    ServiceProbeStatus.available => l.serviceAvailable,
    ServiceProbeStatus.restricted => l.serviceRestricted,
    ServiceProbeStatus.unavailable => l.serviceUnavailable,
    ServiceProbeStatus.disallowedIsp => l.serviceDisallowedIsp,
    ServiceProbeStatus.blocked => l.serviceBlocked,
    ServiceProbeStatus.unsupportedRegion => l.serviceUnsupportedRegion,
    ServiceProbeStatus.originalsOnly => l.serviceOriginalsOnly,
    ServiceProbeStatus.comingSoon => l.serviceComingSoon,
    ServiceProbeStatus.timeout => l.timeout,
    ServiceProbeStatus.failed => l.serviceFailed,
  };
}

Color _statusColor(BuildContext context, ServiceProbeStatus status) {
  final colors = context.colorScheme;
  return switch (status) {
    ServiceProbeStatus.available => colors.success,
    ServiceProbeStatus.restricted ||
    ServiceProbeStatus.disallowedIsp ||
    ServiceProbeStatus.blocked ||
    ServiceProbeStatus.unsupportedRegion ||
    ServiceProbeStatus.originalsOnly ||
    ServiceProbeStatus.comingSoon => colors.warning,
    ServiceProbeStatus.unavailable ||
    ServiceProbeStatus.timeout ||
    ServiceProbeStatus.failed => colors.error,
  };
}

class _MemberServiceEntry {
  _MemberServiceEntry.fromEntry(ProbeEntry<ServiceCheck> entry)
    : phase = entry.phase,
      check = entry.value;

  final ProbePhase phase;
  final ServiceCheck? check;

  (String, Color) statusOf(BuildContext context) {
    final idle = context.colorScheme.onSurfaceVariant;
    final check = this.check;
    if (phase == ProbePhase.probing) {
      return (context.appLocalizations.loading, idle);
    }
    if (check == null) {
      if (phase == ProbePhase.failed) {
        return (
          _statusLabel(context, ServiceProbeStatus.failed),
          context.colorScheme.error,
        );
      }
      return (context.appLocalizations.servicePending, idle);
    }
    if (check.status == ServiceProbeStatus.available && check.delay != null) {
      return ('${check.delay} ms', idle);
    }
    return (
      _statusLabel(context, check.status),
      _statusColor(context, check.status),
    );
  }

  Color? dotOf(BuildContext context) {
    final check = this.check;
    if (check != null) {
      return _statusColor(context, check.status);
    }
    return phase == ProbePhase.failed ? context.colorScheme.error : null;
  }
}

final _routeFeedProvider = Provider.autoDispose<void>((ref) {
  final tracker = ref.read(routeTrackerProvider.notifier);
  tracker.attach();
  ref.onDispose(tracker.detach);
});

class MemberServiceStatus extends ConsumerWidget {
  const MemberServiceStatus({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = context.appLocalizations;
    final connected = ref.watch(memberConnectionStatusProvider) == 'connected';
    if (connected) ref.watch(_routeFeedProvider);
    final ready =
        connected &&
        ref.watch(routeTrackerProvider.select((r) => r.live && r.proxied));
    final targets = ref.watch(enabledServiceTargetsProvider);
    final state = ref.watch(serviceStatusProvider);
    final services = ref.read(serviceStatusProvider.notifier);
    final busy = targets.any(state.isLoading);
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
              Text(app.serviceStatus, style: AppTextStyle.headline.of(context)),
              TonalButton(
                label: busy ? app.loading : app.serviceCheckAll,
                onPressed: ready && !busy && targets.isNotEmpty
                    ? () => services.refresh(targets)
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final (index, target) in targets.indexed) ...[
            if (index > 0) const Divider(height: 1),
            _ServiceRow(
              target: target,
              entry: ready
                  ? _MemberServiceEntry.fromEntry(state.entryOf(target))
                  : null,
              onPressed: ready && !state.isLoading(target)
                  ? () => services.refresh([target])
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({
    required this.target,
    required this.entry,
    required this.onPressed,
  });

  final ServiceTarget target;
  final _MemberServiceEntry? entry;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final app = context.appLocalizations;
    final colors = context.colorScheme;
    final (status, color) =
        entry?.statusOf(context) ??
        (app.servicePending, colors.onSurfaceVariant);
    final region = entry?.check?.region;
    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.sm,
      minimum: const BoxConstraints(minHeight: 46),
      onPressed: onPressed,
      child: Row(
        children: [
          SvgPicture.asset(
            'assets/images/services/${target.icon}.svg',
            width: 20,
            height: 20,
            excludeFromSemantics: true,
            theme: SvgTheme(currentColor: colors.onSurface),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              target.label,
              style: AppTextStyle.subheadline.of(context, emphasized: true),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              [?region, status].join(' · '),
              textAlign: TextAlign.end,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: entry?.dotOf(context) ?? color),
            ),
          ),
        ],
      ),
    );
  }
}
