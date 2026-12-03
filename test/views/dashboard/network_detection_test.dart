import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container.listen(groupsProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  Future<void> pumpPhone(WidgetTester tester) async {
    const size = Size(390, 844);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    container.read(viewSizeProvider.notifier).value = size;
    container.read(groupsProvider.notifier).value = const [
      Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        all: [Proxy(name: 'N0', type: 'ss')],
      ),
    ];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: DashboardView(platform: SupportPlatform.Android),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('the detection card switches tabs on tap', (tester) async {
    await pumpPhone(tester);
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(find.text('Entry：'), findsOneWidget);
    expect(find.text('Exit：'), findsOneWidget);

    await tester.tap(find.text('Entry'));
    await tester.pump();
    expect(find.text('Node'), findsOneWidget);
    expect(find.text('Location'), findsOneWidget);
    expect(find.text('Entry：'), findsNothing);

    await tester.tap(find.text('Exit'));
    await tester.pump();
    expect(find.text('Region'), findsOneWidget);
    expect(find.text('ASN'), findsOneWidget);
    expect(find.text('Node'), findsNothing);

    await tester.tap(find.text('Chain'));
    await tester.pump();
    expect(find.text('Entry：'), findsOneWidget);
    expect(find.text('Exit：'), findsOneWidget);
  });
}
