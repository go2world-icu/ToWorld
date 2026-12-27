import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/mitm_certificate.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:fl_clash/xboard/ios_certificate.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ios_member_setting_controls.dart';
import 'ios_member_strings.dart';
import 'member_connection.dart';

class IosMitmCertificateItem extends ConsumerWidget {
  const IosMitmCertificateItem({super.key});

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final l = context.appLocalizations;
    final ca = ref.read(mitmCaProvider.notifier);
    final read = await globalState.safeRun(
      () async => (await ca.current(),),
      title: l.certificate,
      silence: false,
    );
    if (!context.mounted || read == null) return;
    if (read.$1 == null) {
      final generate = await dialogs.showMessage(
        title: l.generateCertificate,
        message: TextSpan(text: l.mitmNoCertificateTip),
        confirmText: l.generate,
      );
      if (generate != true || !context.mounted) return;
      if (!await ensureMitmCertificate(ca, l.generateCertificate)) {
        return;
      }
    }
    if (context.mounted) {
      openIosMemberSettings(context, const _IosCertificatePage());
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.certificate),
      title: Text(l.certificate),
      subtitle: Text(
        mitmTrustLabel(l, ref.watch(mitmTrustStateProvider)) ??
            l.mitmTrustChecking,
      ),
      trailing: const GlyphIcon(AppGlyphs.chevronForward),
      onTap: () => _open(context, ref),
    );
  }
}

class _IosCertificatePage extends ConsumerStatefulWidget {
  const _IosCertificatePage();

  @override
  ConsumerState<_IosCertificatePage> createState() =>
      _IosCertificatePageState();
}

class _IosCertificatePageState extends ConsumerState<_IosCertificatePage> {
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<IosCertificateSettingsTarget>? _settingsReturns;
  bool _busy = false;
  bool _openTrustAfterProfile = false;
  String? _trustPromptedFingerprint;
  Timer? _reminder;

  void _updateProgress() {
    _reminder?.cancel();
    final sentAt = iosProfileProgress.value?.sentAt;
    if (sentAt != null) {
      final remaining = sentAt
          .add(const Duration(minutes: 8))
          .difference(DateTime.now());
      if (remaining > Duration.zero) {
        _reminder = Timer(remaining, _updateProgress);
      }
    }
    setState(() {});
  }

  bool get _online =>
      ref.read(memberConnectionStatusProvider) == 'connected' &&
      ref.read(coreStatusProvider) == CoreStatus.connected;

  @override
  void initState() {
    super.initState();
    iosProfileProgress.addListener(_updateProgress);
    _updateProgress();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _updateProgress();
        _refresh();
      },
    );
    _settingsReturns = iosCertificateSettingsReturns.listen(
      _handleSettingsReturn,
    );
    _refresh();
  }

  void _handleSettingsReturn(IosCertificateSettingsTarget target) {
    if (target == IosCertificateSettingsTarget.profile) {
      _openTrustAfterProfile = true;
    }
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (!_online) return;
    await ref.read(mitmTrustStateProvider.notifier).refresh();
    if (!mounted || !_openTrustAfterProfile) return;
    _openTrustAfterProfile = false;
    if (ref.read(mitmTrustStateProvider).value?.trust == MitmTrust.ready) {
      return;
    }
    final fingerprint = ref.read(mitmCaProvider).value?.fingerprint;
    if (fingerprint == null || _trustPromptedFingerprint == fingerprint) {
      return;
    }
    _trustPromptedFingerprint = fingerprint;
    try {
      await openIosCertificateSettings(IosCertificateSettingsTarget.trust);
    } catch (_) {
      // The trust step stays tappable if the automatic handoff is unavailable.
    }
  }

  @override
  void dispose() {
    iosProfileProgress.removeListener(_updateProgress);
    _reminder?.cancel();
    unawaited(_settingsReturns?.cancel());
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        dialogs.showBanner(
          context.iosMemberStrings.certificateActionFailed,
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSettings(IosCertificateSettingsTarget target) async {
    final fingerprint = ref.read(mitmCaProvider).value?.fingerprint;
    if (target == IosCertificateSettingsTarget.trust && fingerprint != null) {
      _trustPromptedFingerprint = fingerprint;
    }
    await _runAction(() async {
      if (!await openIosCertificateSettings(target)) {
        throw StateError('Settings unavailable');
      }
    });
  }

  Future<void> _install() async {
    if (_busy) return;
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: context.iosMemberStrings.installCertificateProfile,
      message: TextSpan(text: context.iosMemberStrings.certificateConsent),
      confirmText: l.confirm,
    );
    if (!mounted || confirmed != true) return;
    await _runAction(() async {
      if (!_online) throw StateError('Offline');
      final outcome = await ref.read(mitmTrustStateProvider.notifier).install();
      if (outcome != MitmInstallOutcome.prompted) {
        throw StateError('Profile unavailable');
      }
    });
  }

  Future<void> _regenerate() async {
    if (_busy) return;
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l.regenerateCertificate,
      message: TextSpan(
        text:
            '${l.regenerateCertificateTip}\n\n${context.iosMemberStrings.removeOldProfile}',
      ),
      destructive: true,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _runAction(() async {
      if (!_online) throw StateError('Offline');
      await ref.read(mitmTrustStateProvider.notifier).regenerate();
    });
  }

  Future<void> _export(MitmCertificate certificate) async {
    if (await exportIosCertificate(certificate) && mounted) {
      dialogs.showBanner(
        context.appLocalizations.exportSuccess,
        level: BannerLevel.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.appLocalizations;
    final strings = context.iosMemberStrings;
    final online =
        ref.watch(memberConnectionStatusProvider) == 'connected' &&
        ref.watch(coreStatusProvider) == CoreStatus.connected;
    ref.listen(memberConnectionStatusProvider, (_, status) {
      if (status == 'connected' &&
          ref.read(coreStatusProvider) == CoreStatus.connected) {
        _refresh();
      }
    });
    ref.listen(coreStatusProvider, (_, status) {
      if (status == CoreStatus.connected &&
          ref.read(memberConnectionStatusProvider) == 'connected') {
        _refresh();
      }
    });
    final certificate = ref.watch(mitmCaProvider).asData?.value;
    final trust = ref.watch(mitmTrustStateProvider);
    final trusted = trust.asData?.value.trust == MitmTrust.ready;
    return IosMemberSettingsPage(
      title: app.certificate,
      isLoading: _busy || trust.isLoading,
      sections: [
        if (!online)
          generateSection(
            items: [
              ListItem(
                leading: const GlyphIcon(AppGlyphs.lockOpen),
                title: Text(strings.connectFirst),
              ),
            ],
            last: true,
          )
        else if (certificate == null)
          generateSection(
            items: [ListItem(title: Text(app.mitmTrustNotGenerated))],
            last: true,
          )
        else ...[
          generateSection(
            items: [
              ListItem(
                title: Text(app.status),
                subtitle: Text(
                  mitmTrustLabel(app, trust) ?? app.mitmTrustChecking,
                ),
              ),
              ListItem(
                title: Text(certificate.subject),
                subtitle: Text(app.validUntil(certificate.notAfter.show)),
              ),
              ListItem(
                title: const Text('SHA-256'),
                subtitle: Text(
                  certificate.fingerprint,
                  style: AppTextStyle.footnote.of(context),
                ),
              ),
            ],
          ),
          if (!trusted)
            generateSection(
              items: [
                ListItem(
                  title: Text(
                    strings.downloadProfile,
                    style: TextStyle(color: context.colorScheme.primary),
                  ),
                  subtitle: Text(switch (iosProfileProgress.value
                      ?.forCertificate(
                        certificate.fingerprint,
                        DateTime.now(),
                      )) {
                    ProfileStage.waiting => strings.waitingProfile,
                    ProfileStage.sent => strings.sentProfile,
                    ProfileStage.retry => strings.retryProfile,
                    ProfileStage.expired => strings.expiredProfile,
                    null => strings.allowProfile,
                  }),
                  onTap: _install,
                ),
                ListItem(
                  title: Text(strings.installProfile),
                  subtitle: Text(strings.installProfilePath),
                  trailing: const GlyphIcon(AppGlyphs.chevronForward),
                  onTap: () =>
                      _openSettings(IosCertificateSettingsTarget.profile),
                ),
                ListItem(
                  title: Text(strings.trustProfile),
                  subtitle: Text(strings.trustProfilePath),
                  trailing: const GlyphIcon(AppGlyphs.chevronForward),
                  onTap: () =>
                      _openSettings(IosCertificateSettingsTarget.trust),
                ),
              ],
            ),
          generateSection(
            items: [
              ListItem(
                title: Text(app.exportCertificate),
                onTap: () => _runAction(() => _export(certificate)),
              ),
              ListItem(
                title: Text(
                  app.regenerateCertificate,
                  style: TextStyle(color: context.colorScheme.error),
                ),
                onTap: _regenerate,
              ),
            ],
            last: true,
          ),
        ],
      ],
    );
  }
}
