import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:fl_clash/xboard/update/fork_update_action.dart';
import 'package:fl_clash/xboard/update/fork_update_settings.dart';
import 'package:fl_clash/xboard/update/fork_update_state.dart';
import 'package:fl_clash/xboard/update/fork_update_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'member_health_tools.dart';

class MemberAboutPage extends ConsumerWidget {
  const MemberAboutPage({super.key});

  Future<void> _checkUpdate(WidgetRef ref) async {
    await ref.read(forkUpdateActionProvider.notifier).check(user: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final isLoading = ref.watch(
      forkUpdateActionProvider.select((state) => state is ForkUpdateChecking),
    );
    final filledPrefixIcons = ListLeadingStyle.maybeOf(context)?.toneOf != null;
    final badgeRowHeight = filledPrefixIcons
        ? null
        : MeasureScope.of(
            context,
          ).listTwoLineRowHeight(ListTextScope.of(context));

    Widget buildLeading(Glyph glyph) {
      if (filledPrefixIcons) return GlyphIcon(glyph);
      return Builder(
        builder: (context) {
          final colorScheme = context.colorScheme;
          return DecoratedBox(
            decoration: ShapeDecoration(
              color: context.raisedSurfaceLevel.colorOf(colorScheme),
              shape: AppShape.md,
            ),
            child: SizedBox.square(
              dimension: 40,
              child: Center(
                child: GlyphIcon(
                  glyph,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        },
      );
    }

    return Scaffold(
      isLoading: isLoading,
      title: appLocalizations.about,
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        children: [
          _AboutHero(
            onCheckUpdate: () {
              _checkUpdate(ref);
            },
          ),
          const SizedBox(height: 8),
          generateSection(
            title: appLocalizations.update,
            items: [
              ConfigToggleItem(
                leading: buildLeading(AppGlyphs.autoCheckUpdate),
                minHeight: badgeRowHeight,
                title: (l) => l.autoCheckUpdate,
                selector: forkUpdateSettingsProvider.select(
                  (state) => state.autoCheck,
                ),
                onChanged: (ref, value) {
                  unawaited(
                    ref
                        .read(forkUpdateSettingsProvider.notifier)
                        .setAutoCheck(value),
                  );
                },
              ),
              ConfigOptionsItem<UpdateChannel>(
                leading: buildLeading(AppGlyphs.updateChannel),
                minHeight: badgeRowHeight,
                title: (l) => l.updateChannel,
                options: UpdateChannel.values,
                textBuilder: (channel) => channel.label,
                selector: forkUpdateSettingsProvider.select(
                  (state) => state.channel,
                ),
                onChanged: (ref, value) {
                  unawaited(
                    ref
                        .read(forkUpdateSettingsProvider.notifier)
                        .setChannel(value),
                  );
                },
              ),
            ],
          ),
          const ForkUpdateStatusSection(),
        ],
      ),
    );
  }
}

class _AboutHero extends ConsumerWidget {
  final VoidCallback onCheckUpdate;

  const _AboutHero({required this.onCheckUpdate});

  static const _logoSize = 96.0;
  static const _logoInset = 14.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = _Pill(
      label: installedVersionLabel(globalState.packageInfo.version),
      color: context.colorScheme.primary,
      foregroundColor: context.colorScheme.onPrimary,
    );
    final colorScheme = context.colorScheme;
    final appLocalizations = context.appLocalizations;
    return Padding(
      padding: context.listInsets.page(top: infoSectionSpacing),
      child: Column(
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(
              color: context.raisedSurfaceLevel.colorOf(colorScheme),
              shape: AppShape.all(AppCorner.fit(_logoSize)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(_logoInset),
              child: Image.asset(
                'assets/images/icon.png',
                width: _logoSize - _logoInset * 2,
                height: _logoSize - _logoInset * 2,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            appName,
            style: AppTextStyle.title2.of(context, emphasized: true),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _VersionUnlock(
                onReached: () => unlockMemberHealthTools(context, ref),
                child: version,
              ),
              _Pill(
                label: 'GPL-3.0',
                color: context.raisedSurfaceLevel.colorOf(colorScheme),
                foregroundColor: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              appLocalizations.desc,
              textAlign: TextAlign.center,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: colorScheme.onSurfaceVariant, height: 1.5),
            ),
          ),
          const SizedBox(height: 20),
          TonalButton(
            size: TonalButtonSize.bar,
            glyph: AppGlyphs.sync,
            label: appLocalizations.checkUpdate,
            onPressed: onCheckUpdate,
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final Color foregroundColor;

  const _Pill({
    required this.label,
    required this.color,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(color: color, shape: AppShape.full),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Text(
          label,
          style: AppTextStyle.caption1
              .of(context, emphasized: true)
              .copyWith(color: foregroundColor),
        ),
      ),
    );
  }
}

class _VersionUnlock extends StatefulWidget {
  final Widget child;
  final VoidCallback onReached;

  const _VersionUnlock({required this.child, required this.onReached});

  @override
  State<_VersionUnlock> createState() => _VersionUnlockState();
}

class _VersionUnlockState extends State<_VersionUnlock> {
  int _counter = 0;
  Timer? _timer;

  void _handleTap() {
    _counter++;
    if (_counter >= 7) {
      widget.onReached();
      _resetCounter();
    } else {
      _timer?.cancel();
      _timer = Timer(const Duration(seconds: 1), _resetCounter);
    }
  }

  void _resetCounter() {
    _counter = 0;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(onTap: _handleTap, child: widget.child);
  }
}
