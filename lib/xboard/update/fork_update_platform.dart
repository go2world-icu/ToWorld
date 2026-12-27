import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/dialog.dart';
import 'package:fl_clash/common/macos_update.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/desktop/privilege.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' show join;

import 'fork_update_state.dart';

enum ForkInstallOutcome { installed, exitRequired, aborted, failed }

abstract interface class ForkUpdatePlatform {
  SelfUpdateAsset? get selfUpdateAsset;

  Future<String> prepare(String path, String directory);

  Future<ForkInstallOutcome> install(ForkUpdateReady download);
}

Future<String> forkMacosInstallFailurePath() async {
  return join(await appPath.homeDirPath, 'xboard_update_install_failed');
}

class SystemForkUpdatePlatform implements ForkUpdatePlatform {
  final MacosAppUpdate? _macosUpdate = switch (system.isMacOS
      ? appBundleOf(Platform.resolvedExecutable)
      : null) {
    final bundle? => MacosAppUpdate(bundle),
    null => null,
  };

  @override
  SelfUpdateAsset? get selfUpdateAsset {
    final replaceable = system.isWindows
        ? File(join(appPath.executableDirPath, 'unins000.exe')).existsSync()
        : _macosUpdate?.canReplace ?? false;
    return selfUpdateAssetFor(Abi.current(), replaceable: replaceable);
  }

  @override
  Future<ForkInstallOutcome> install(ForkUpdateReady download) async {
    if (system.isAndroid) return _installAndroid(download);
    if (system.isWindows) return _installWindows(download);
    if (system.isMacOS) return _installMacos(download);
    return ForkInstallOutcome.failed;
  }

  @override
  Future<String> prepare(String path, String directory) async {
    final macos = _macosUpdate;
    if (!system.isMacOS || macos == null) return path;
    return macos.stage(path, directory);
  }

  Future<ForkInstallOutcome> _installAndroid(ForkUpdateReady download) async {
    final android = app;
    if (android == null) return ForkInstallOutcome.failed;
    try {
      if (!await android.canRequestPackageInstalls()) {
        final l = currentAppLocalizations;
        final open = await dialogs.showMessage(
          title: l.updateInstallPermissionRequired,
          message: TextSpan(text: l.updateInstallPermissionDesc),
          confirmText: l.openSettings,
        );
        if (open != true) return ForkInstallOutcome.aborted;
        if (await android.openInstallPermissionSettings()) {
          return ForkInstallOutcome.aborted;
        }
        return ForkInstallOutcome.failed;
      }
      final status = await android.installPackage(download.path);
      if (packageInstallAborted(status)) return ForkInstallOutcome.aborted;
      if (status != null && packageInstallFailed(status)) {
        return ForkInstallOutcome.failed;
      }
      return ForkInstallOutcome.installed;
    } catch (error) {
      commonPrint.log(
        'Android update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return ForkInstallOutcome.failed;
    }
  }

  Future<ForkInstallOutcome> _installWindows(ForkUpdateReady download) async {
    final win = windows;
    if (win == null) return ForkInstallOutcome.failed;
    try {
      final exitCode = await win.runas(
        download.path,
        '/SILENT /SUPPRESSMSGBOXES /NORESTART /SP- /updatefrom=$pid',
      );
      return exitCode != null
          ? ForkInstallOutcome.exitRequired
          : ForkInstallOutcome.failed;
    } catch (error) {
      commonPrint.log(
        'Windows update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return ForkInstallOutcome.failed;
    }
  }

  Future<ForkInstallOutcome> _installMacos(ForkUpdateReady download) async {
    final macos = _macosUpdate;
    if (macos == null) return ForkInstallOutcome.failed;
    try {
      final started = await macos.install(
        staged: download.path,
        tag: download.tag,
        marker: await forkMacosInstallFailurePath(),
      );
      return started
          ? ForkInstallOutcome.exitRequired
          : ForkInstallOutcome.aborted;
    } catch (error) {
      commonPrint.log(
        'macOS update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return ForkInstallOutcome.failed;
    }
  }
}

final forkUpdatePlatformProvider = Provider<ForkUpdatePlatform>(
  (ref) => SystemForkUpdatePlatform(),
);
