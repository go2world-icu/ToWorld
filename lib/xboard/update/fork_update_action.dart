import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken, DioException, RequestOptions;
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/changelog.dart';
import 'package:fl_clash/common/dialog.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/macos_update.dart';
import 'package:fl_clash/common/package.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/error_message.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/changelog.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' show join;
import 'package:prism_ui/prism_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'fork_update_platform.dart';
import 'fork_update_service.dart';
import 'fork_update_settings.dart';
import 'fork_update_state.dart';
import 'update_source.dart';

final forkUpdateServiceProvider = Provider<ForkUpdateClient>(
  (ref) => ForkUpdateService(),
);

final forkUpdateActionProvider =
    NotifierProvider<ForkUpdateAction, ForkUpdateState>(ForkUpdateAction.new);

class ForkUpdateAction extends Notifier<ForkUpdateState> {
  CancelToken? _cancelToken;
  bool _installing = false;

  @override
  ForkUpdateState build() => const ForkUpdateIdle();

  Future<void> check({bool user = false}) async {
    switch (state) {
      case ForkUpdateChecking(user: final asked):
        if (user && !asked) state = const ForkUpdateChecking(user: true);
        return;
      case ForkUpdatePrompting():
      case ForkUpdateDownloading():
      case ForkUpdateReady():
        return;
      case ForkUpdateIdle():
        break;
    }
    final settings = ref.read(forkUpdateSettingsProvider);
    if (!user && !settings.autoCheck) return;
    state = ForkUpdateChecking(user: user);
    ForkRelease? release;
    try {
      release = await ref
          .read(forkUpdateServiceProvider)
          .checkForUpdate(
            channel: settings.channel,
            installedVersion: globalState.packageInfo.version,
          );
    } catch (error) {
      final askedByUser = switch (state) {
        ForkUpdateChecking(user: final asked) => asked,
        _ => user,
      };
      commonPrint.log(
        'Fork update check failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      if (askedByUser) _report(currentAppLocalizations.checkUpdate, error);
      state = const ForkUpdateIdle();
      return;
    }
    final askedByUser = switch (state) {
      ForkUpdateChecking(user: final asked) => asked,
      _ => user,
    };
    if (release == null) {
      if (askedByUser) {
        unawaited(
          dialogs.showAlert(
            title: currentAppLocalizations.checkUpdate,
            message: TextSpan(text: currentAppLocalizations.checkUpdateError),
          ),
        );
      }
      state = const ForkUpdateIdle();
      return;
    }
    await _prompt(release, user: askedByUser, settings: settings);
  }

  Future<void> _prompt(
    ForkRelease release, {
    required bool user,
    required ForkUpdateSettings settings,
  }) async {
    final asset = ref.read(forkUpdatePlatformProvider).selfUpdateAsset;
    state = const ForkUpdatePrompting();
    bool? accepted;
    final l = currentAppLocalizations;
    try {
      accepted = await dialogs.showMessage(
        title: l.discoverNewVersion,
        message: _releaseSpan(release),
        confirmText: asset == null ? l.goDownload : l.update,
        cancelText: user ? null : l.noLongerRemind,
        autofocusConfirm: true,
      );
    } finally {
      if (state is ForkUpdatePrompting) state = const ForkUpdateIdle();
    }
    if (accepted == true) {
      if (asset == null) {
        unawaited(_openReleaseLink(release.tag));
      } else {
        unawaited(
          _download(
            release.tag,
            updateAssetName(release.tag, asset),
            settings.channel,
          ),
        );
      }
    } else if (!user && accepted == false) {
      unawaited(
        ref.read(forkUpdateSettingsProvider.notifier).setAutoCheck(false),
      );
    }
  }

  Future<void> _download(String tag, String name, UpdateChannel channel) async {
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    state = ForkUpdateDownloading(tag);
    dialogs.showBanner(currentAppLocalizations.updateDownloadStarted);
    try {
      final directory = await _downloadDirectory();
      await _clearUpdateDirectory(directory);
      await Directory(directory).create(recursive: true);
      var shown = 0;
      final path = await ref
          .read(forkUpdateServiceProvider)
          .downloadVerifiedRelease(
            channel: channel,
            tag: tag,
            name: name,
            directory: directory,
            cancelToken: cancelToken,
            onReceiveProgress: (received, total) {
              if (state is! ForkUpdateDownloading) return;
              final step = total > 0 ? total / 100 : 1 << 20;
              if (received - shown < step && received != total) return;
              shown = received;
              state = ForkUpdateDownloading(
                tag,
                received: received,
                total: total,
              );
            },
          );
      if (cancelToken.cancelError case final cancelled?) throw cancelled;
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: name),
          reason: 'cancelled',
        );
      }
      final ready = await ref
          .read(forkUpdatePlatformProvider)
          .prepare(path, directory);
      if (cancelToken.cancelError case final cancelled?) throw cancelled;
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: name),
          reason: 'cancelled',
        );
      }
      state = ForkUpdateReady(tag, ready);
      dialogs.showBanner(
        currentAppLocalizations.updateReadyTip,
        level: BannerLevel.success,
        onTap: () => unawaited(install()),
      );
    } catch (error) {
      state = const ForkUpdateIdle();
      await _clearUpdateDirectory(null);
      if (error is DioException && CancelToken.isCancel(error)) return;
      if (error is ReleaseFileMissingException) {
        unawaited(_openReleaseLink(tag));
        dialogs.showBanner(currentAppLocalizations.updateFileMissing);
        return;
      }
      commonPrint.log(
        'Fork update download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showFailure(
        tag,
        userFacingErrorMessage(error, currentAppLocalizations),
      );
    } finally {
      if (identical(_cancelToken, cancelToken)) _cancelToken = null;
    }
  }

  void cancelDownload() {
    _cancelToken?.cancel();
  }

  Future<void> install() async {
    final download = state;
    if (download is! ForkUpdateReady || _installing) return;
    _installing = true;
    state = const ForkUpdatePrompting();
    try {
      final outcome = await ref
          .read(forkUpdatePlatformProvider)
          .install(download);
      switch (outcome) {
        case ForkInstallOutcome.installed:
          await _clearUpdateDirectory(null);
          state = const ForkUpdateIdle();
        case ForkInstallOutcome.exitRequired:
          await ref.read(systemActionProvider.notifier).handleExit();
          state = download;
        case ForkInstallOutcome.aborted:
          state = download;
        case ForkInstallOutcome.failed:
          state = download;
          await _showFailure(
            download.tag,
            currentAppLocalizations.updateInstallFailed,
          );
      }
    } catch (error) {
      commonPrint.log(
        'Fork update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      state = download;
      await _showFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
    } finally {
      _installing = false;
    }
  }

  Future<void> settle() async {
    final failure = system.isMacOS
        ? await takeMacosInstallFailure(await forkMacosInstallFailurePath())
        : null;
    await _clearUpdateDirectory(null);
    if (failure == null) return;
    commonPrint.log(
      'Fork update install failed: ${failure.reason}',
      logLevel: LogLevel.warning,
    );
    await _showFailure(
      failure.tag,
      currentAppLocalizations.updateInstallFailed,
    );
  }

  Future<String> _downloadDirectory() async {
    return join(await appPath.homeDirPath, 'xboard_update');
  }

  Future<void> _clearUpdateDirectory([String? directory]) async {
    try {
      final path = directory ?? await _downloadDirectory();
      final entity = Directory(path);
      if (await entity.exists()) await entity.delete(recursive: true);
      if (system.isMacOS) {
        final marker = File(await forkMacosInstallFailurePath());
        if (await marker.exists()) await marker.delete();
      }
    } catch (error) {
      commonPrint.log(
        'Clearing fork update files failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<void> _openReleaseLink(String tag) async {
    try {
      final uri = await ref.read(forkUpdateServiceProvider).releaseLink(tag);
      await launchUrl(uri);
    } catch (error) {
      commonPrint.log(
        'Fork release page failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  void _report(String title, Object error) {
    unawaited(
      dialogs.showAlert(
        title: title,
        message: TextSpan(
          text: userFacingErrorMessage(error, currentAppLocalizations),
        ),
      ),
    );
  }

  Future<void> _showFailure(String tag, String message) async {
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.updateFailed,
      message: TextSpan(text: message),
      confirmText: currentAppLocalizations.goDownload,
    );
    if (res == true) unawaited(_openReleaseLink(tag));
  }

  TextSpan _releaseSpan(ForkRelease release) {
    final context = globalState.navigatorKey.currentContext;
    final version = parseReleaseChangelog(release.body);
    if (context == null) {
      final lines = parseReleaseBody(release.body);
      return TextSpan(
        text: [release.tag, ...lines.map((line) => '- $line')].join('\n'),
      );
    }
    return TextSpan(
      text: '${release.tag} \n',
      style: AppTextStyle.title2.of(context),
      children: version == null
          ? [
              TextSpan(text: '\n', style: AppTextStyle.subheadline.of(context)),
              for (final item in parseReleaseBody(release.body))
                TextSpan(
                  text: '- $item \n',
                  style: AppTextStyle.subheadline.of(context),
                ),
            ]
          : _changelogSpans(context, version),
    );
  }

  List<TextSpan> _changelogSpans(
    BuildContext context,
    ChangelogVersion version,
  ) {
    return [
      for (final group in version.visibleGroups) ...[
        TextSpan(
          text:
              '\n${changelogGroupTitle(currentAppLocalizations, group.type)}\n',
          style: AppTextStyle.subheadline
              .of(context, emphasized: true)
              .copyWith(
                color: group.type == ChangelogType.breaking
                    ? context.colorScheme.error
                    : context.colorScheme.primary,
              ),
        ),
        for (final entry in group.entries)
          TextSpan(
            text: '• ${entry.text}\n',
            style: AppTextStyle.subheadline.of(context),
          ),
      ],
    ];
  }
}
