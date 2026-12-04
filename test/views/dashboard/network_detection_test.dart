import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/preferences.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

class _FakeHttpClientResponse extends Fake implements HttpClientResponse {
  _FakeHttpClientResponse(this._body);

  final String _body;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  Stream<S> transform<S>(StreamTransformer<List<int>, S> transformer) {
    return Stream<S>.value(_body as S);
  }
}

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
  _FakeHttpClientRequest(this._response);

  final HttpClientResponse _response;

  @override
  Future<HttpClientResponse> close() async => _response;
}

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._body);

  final String _body;

  @override
  set findProxy(String Function(Uri url)? findProxy) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _FakeHttpClientRequest(_FakeHttpClientResponse(_body));
  }

  @override
  void close({bool force = false}) {}
}

HttpClient _fakeHttpClient(String body) => _FakeHttpClient(body);

void main() {
  late Directory appPathsRoot;

  setUpAll(() async {
    registerFallbackValue(const OutboundIpParams(timeout: 0));
    appPathsRoot = Directory.systemTemp.createTempSync('network_detection');
    await useAppPaths(appPathsRoot);
  });

  tearDownAll(() {
    if (appPathsRoot.existsSync()) {
      appPathsRoot.deleteSync(recursive: true);
    }
  });

  late ProviderContainer container;

  setUp(() async {
    await mockPreferences();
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

  Future<void> pumpProbingCard(
    WidgetTester tester, {
    required _MockCore core,
    required Map<String, String> selected,
    Group? group,
    bool isStart = true,
    String httpBody =
        '{"status":"success","query":"127.0.0.1",'
        '"country":"United States","countryCode":"US",'
        '"regionName":"California","city":"Los Angeles",'
        '"as":"AS1234 Example","org":"Example"}',
  }) async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        isStartProvider.overrideWithValue(isStart),
        selectedMapProvider.overrideWithValue(selected),
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: true,
            synced: true,
            live: true,
          ),
        ),
      ],
    );
    globalState.container = container;
    container.listen(groupsProvider, (_, _) {});
    container.read(groupsProvider.notifier).value = [
      group ??
          const Group(
            type: GroupType.Selector,
            name: 'G0',
            hidden: false,
            all: [Proxy(name: 'N0', type: 'ss')],
          ),
    ];
    const size = Size(390, 844);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    container.read(viewSizeProvider.notifier).value = size;
    await HttpOverrides.runZoned(() async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              child: DashboardView(platform: SupportPlatform.Android),
            ),
          ),
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        await Future<void>.delayed(const Duration(seconds: 1));
        await tester.pump();
      });
    }, createHttpClient: (_) => _fakeHttpClient(httpBody));
    await tester.pump();
  }

  Finder inCard(Finder finder) =>
      find.descendant(of: find.byType(NetworkDetectionCard), matching: finder);

  void stubNoLiveConnections(_MockCore core) {
    when(() => core.getConnectionsWith(any())).thenAnswer((invocation) async {
      final present = invocation.positionalArguments.single as dynamic;
      return present(const <TrackerInfo>[]);
    });
  }

  testWidgets('a single node relaying abroad shows Relay and its landing', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getProxyDefinition('N0')).thenAnswer(
      (_) async => {
        'name': 'N0',
        'type': 'trojan',
        'server': '127.0.0.1',
        'port': 443,
      },
    );
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"1.2.3.4",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: ['N0'],
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    stubNoLiveConnections(core);
    await pumpProbingCard(tester, core: core, selected: const {'G0': 'N0'});
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.text('Relay')), findsOneWidget);
    expect(inCard(find.text('127.0.***.***')), findsOneWidget);
    expect(inCard(find.text('1.2.***.***')), findsOneWidget);
    expect(inCard(find.text('Check failed')), findsNothing);
    expect(inCard(find.textContaining('Unconfirmed')), findsOneWidget);

    await tester.tap(find.text('Exit'));
    await tester.pump();
    expect(find.text('Region'), findsOneWidget);
    expect(inCard(find.text('1.2.***.***')), findsOneWidget);
    expect(find.text('120ms'), findsOneWidget);
  });

  testWidgets(
    'a single node entering and leaving on one address shows Direct',
    (tester) async {
      final core = _MockCore();
      when(() => core.getProxyDefinition('N0')).thenAnswer(
        (_) async => {
          'name': 'N0',
          'type': 'trojan',
          'server': '1.2.3.4',
          'port': 443,
        },
      );
      when(() => core.outboundIp(any())).thenAnswer(
        (_) async => const OutboundIpResult(
          url: 'http://ip-api.com/json',
          body:
              '{"status":"success","query":"1.2.3.4",'
              '"country":"United States","countryCode":"US",'
              '"regionName":"California","city":"Los Angeles",'
              '"as":"AS1234 Example","org":"Example"}',
          chains: ['N0'],
          delay: 120,
          coreEpoch: 1,
          routeVersion: 1,
        ),
      );
      stubNoLiveConnections(core);
      await pumpProbingCard(tester, core: core, selected: const {'G0': 'N0'});
      await tester.ensureVisible(find.byType(NetworkDetectionCard));
      await tester.pump();

      expect(inCard(find.text('Direct')), findsOneWidget);
      expect(inCard(find.text('1.2.***.***')), findsWidgets);

      await tester.tap(find.text('Exit'));
      await tester.pump();
      expect(inCard(find.text('1.2.***.***')), findsOneWidget);
      expect(find.text('120ms'), findsOneWidget);
    },
  );

  testWidgets('a landing probe that missed the leaf leaves no badge claim', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getProxyDefinition('N0')).thenAnswer(
      (_) async => {
        'name': 'N0',
        'type': 'trojan',
        'server': '127.0.0.1',
        'port': 443,
      },
    );
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"1.2.3.4",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: ['DIRECT'],
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    stubNoLiveConnections(core);
    await pumpProbingCard(tester, core: core, selected: const {'G0': 'N0'});
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.text('Unconfirmed')), findsOneWidget);
    expect(inCard(find.text('—')), findsOneWidget);
    expect(inCard(find.text('Check failed')), findsOneWidget);
    expect(inCard(find.text('1.2.***.***')), findsNothing);
  });

  testWidgets('a relay chain renders entry, relay and landing in order', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getProxyDefinition('N0')).thenAnswer(
      (_) async => {
        'name': 'N0',
        'type': 'trojan',
        'server': 'leaf.test',
        'port': 443,
        'dialer-proxy': 'DP1',
      },
    );
    when(() => core.getProxyDefinition('DP1')).thenAnswer(
      (_) async => {
        'name': 'DP1',
        'type': 'trojan',
        'server': '127.0.0.1',
        'port': 8443,
      },
    );
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"9.9.9.9",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: ['N0'],
        delay: 200,
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    stubNoLiveConnections(core);
    await pumpProbingCard(tester, core: core, selected: const {'G0': 'N0'});
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.text('Relay')), findsOneWidget);
    expect(inCard(find.text('Relay · N0 · G0')), findsOneWidget);
    expect(inCard(find.text('9.9.***.***')), findsOneWidget);
    final entryTop = tester.getTopLeft(inCard(find.text('127.0.***.***')));
    final relayTop = tester.getTopLeft(inCard(find.text('Relay · N0 · G0')));
    final landingTop = tester.getTopLeft(inCard(find.text('9.9.***.***')));
    expect(entryTop.dy, lessThan(relayTop.dy));
    expect(relayTop.dy, lessThan(landingTop.dy));

    await tester.tap(find.text('Entry'));
    await tester.pump();
    expect(find.text('DP1'), findsOneWidget);
    expect(find.textContaining('127.0.0.1:8443'), findsOneWidget);

    await tester.tap(find.text('Exit'));
    await tester.pump();
    expect(inCard(find.text('9.9.***.***')), findsOneWidget);
    expect(find.text('200ms'), findsOneWidget);
  });

  testWidgets('a direct selection shows the direct copy and probes nothing', (
    tester,
  ) async {
    final core = _MockCore();
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'DIRECT'},
      group: const Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        now: 'DIRECT',
        all: [Proxy(name: 'N0', type: 'ss')],
      ),
      isStart: false,
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(
      inCard(find.text('Direct outbound — no node chain')),
      findsOneWidget,
    );
    verifyNever(
      () => core.outboundIp(
        any(
          that: isA<OutboundIpParams>().having(
            (params) => params.proxyName,
            'proxyName',
            'DIRECT',
          ),
        ),
      ),
    );
    verifyNever(() => core.getProxyDefinition(any()));
    verifyNever(() => core.getConnectionsWith(any()));
  });

  testWidgets('a stopped core shows the placeholder without probing', (
    tester,
  ) async {
    await pumpPhone(tester);
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.text('Entry：')), findsOneWidget);
    expect(inCard(find.text('Exit：')), findsOneWidget);
    expect(inCard(find.text('—')), findsOneWidget);
    expect(inCard(find.text('Not running')), findsOneWidget);
  });
}
