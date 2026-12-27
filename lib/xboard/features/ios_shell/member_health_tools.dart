import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/developer.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/xboard/services/storage/xboard_storage_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'ios_member_setting_controls.dart';
import 'ios_member_strings.dart';
import 'member_connection.dart';

final _unlockedProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(storageServiceProvider).healthToolsUnlocked(),
);

Future<void> unlockMemberHealthTools(
  BuildContext context,
  WidgetRef ref,
) async {
  var saved = false;
  try {
    saved = await ref.read(storageServiceProvider).unlockHealthTools();
  } catch (_) {
    saved = false;
  }
  if (!context.mounted) return;
  if (saved) ref.invalidate(_unlockedProvider);
  dialogs.showBanner(
    saved
        ? context.iosMemberStrings.healthToolsUnlocked
        : context.appLocalizations.databaseWriteFailedTip,
    level: saved ? BannerLevel.success : BannerLevel.error,
  );
}

class MemberHealthTools extends ConsumerWidget {
  const MemberHealthTools({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unlocked = ref.watch(_unlockedProvider).asData?.value == true;
    if (ref.watch(memberUsesIosTunnelProvider) && !unlocked) {
      return const SizedBox.shrink();
    }
    final app = context.appLocalizations;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: generateGroup([
        IosMemberSettingRow(
          leading: const GlyphIcon(AppGlyphs.requests),
          title: app.requests,
          onPressed: () => openIosMemberSettings(context, const RequestsView()),
        ),
        IosMemberSettingRow(
          leading: const GlyphIcon(AppGlyphs.dataUsage),
          title: app.trafficUsage,
          onPressed: () => openIosMemberSettings(context, const UsageView()),
        ),
        if (unlocked) ...[
          IosMemberSettingRow(
            leading: const GlyphIcon(AppGlyphs.cpu),
            title: app.developerMode,
            onPressed: () =>
                openIosMemberSettings(context, const DeveloperView()),
          ),
          IosMemberSettingRow(
            leading: const GlyphIcon(AppGlyphs.logs),
            title: app.logs,
            onPressed: () => openIosMemberSettings(context, const LogsView()),
          ),
        ],
      ]),
    );
  }
}
