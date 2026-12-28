import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/enum/enum.dart' show TailnetPhase;
import 'package:fl_clash/models/models.dart' show Tailscale;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/config/tailscale.dart';
import 'package:fl_clash/xboard/l10n/member_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  testWidgets('the member panel names ToWorld when Tailscale is suspended', (
    tester,
  ) async {
    final previous = appLocalizationLookup;
    addTearDown(() => appLocalizationLookup = previous);
    appLocalizationLookup = lookupMemberLocalizations;
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        overrides: [
          tailnetPhaseProvider.overrideWithValue(TailnetPhase.suspended),
          tailnetStatusProvider.overrideWith((_) => const Stream.empty()),
          tailscaleSettingProvider.overrideWithBuild(
            (_, _) => const Tailscale(enable: true),
          ),
        ],
        child: const TailnetView(),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Tailscale will connect automatically when ToWorld is no longer suspended.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('FlClash'), findsNothing);
  });
}
