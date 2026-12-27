import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fork_update_action.dart';
import 'fork_update_state.dart';

class ForkUpdateStatusSection extends ConsumerWidget {
  const ForkUpdateStatusSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(forkUpdateActionProvider);
    final l = context.appLocalizations;
    final action = ref.read(forkUpdateActionProvider.notifier);
    return switch (state) {
      ForkUpdateDownloading download => generateSection(
        items: [
          ListItem(
            title: Text(l.downloadingUpdate),
            subtitle: Text(_progressText(download)),
            trailing: TextButton(
              onPressed: action.cancelDownload,
              child: Text(l.cancel),
            ),
          ),
        ],
      ),
      ForkUpdateReady() => generateSection(
        items: [
          ListItem(
            title: Text(l.updateReady),
            subtitle: Text(l.updateReadyTip),
            trailing: TextButton(
              onPressed: () => unawaited(action.install()),
              child: Text(l.installUpdate),
            ),
            onTap: () => unawaited(action.install()),
          ),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

String _progressText(ForkUpdateDownloading download) {
  final received = download.received.traffic.show;
  if (download.total <= 0) return received;
  return '$received / ${download.total.traffic.show}';
}
