import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/widgets/card.dart';
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/core_connections.dart';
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
    bool stubRouteTracker = true,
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
        if (stubRouteTracker)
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
    whenConnections<String?>(core, () async => const <TrackerInfo>[]);
  }

  void stubConnections(_MockCore core, List<TrackerInfo> Function() build) {
    whenConnections<String?>(core, () async => build());
  }

  TrackerInfo liveConnection(String leaf, String remote) => TrackerInfo(
    id: 'c-$leaf',
    start: DateTime.now(),
    metadata: Metadata(network: 'tcp', remoteDestination: remote),
    chains: [leaf],
    rule: 'MATCH',
    rulePayload: '',
  );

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

  testWidgets('the eye button reveals and re-masks both addresses', (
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

    expect(inCard(find.text('127.0.***.***')), findsOneWidget);
    expect(inCard(find.text('1.2.***.***')), findsOneWidget);

    await tester.tap(inCard(find.byTooltip('Show IP')));
    await tester.pump();
    expect(inCard(find.text('127.0.0.1')), findsOneWidget);
    expect(inCard(find.text('1.2.3.4')), findsOneWidget);
    expect(inCard(find.text('127.0.***.***')), findsNothing);
    expect(inCard(find.text('1.2.***.***')), findsNothing);

    await tester.tap(inCard(find.byTooltip('Hide IP')));
    await tester.pump();
    expect(inCard(find.text('127.0.***.***')), findsOneWidget);
    expect(inCard(find.text('1.2.***.***')), findsOneWidget);
  });

  testWidgets('the settings sheet lists sources without a mask switch', (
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
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 120));
    await tester.pump();

    await tester.tap(
      find.ancestor(
        of: inCard(find.byTooltip('Settings')),
        matching: find.byType(DashboardIconButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.text('Mask IP addresses'), findsNothing);
    expect(find.text('Data source'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('ip-api.com'), findsOneWidget);
    expect(find.text('ip.sb'), findsOneWidget);
    expect(find.text('ipwho.is'), findsOneWidget);
    expect(find.text('freeipapi.com'), findsOneWidget);
  });

  testWidgets(
    'a single node entering and leaving on one address shows Direct',
    (tester) async {
      final core = _MockCore();
      when(() => core.getProxyDefinition('N0')).thenAnswer(
        (_) async => {
          'name': 'N0',
          'type': 'trojan',
          // No port on purpose: a real dial to a routable address hangs
          // in sandboxed CI until its timeout and the probe never lands.
          'server': '1.2.3.4',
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
    verifyNever(() => core.getConnectionsWith<String?>(any()));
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

  testWidgets(
    'in rule mode the connection-derived node wins over a stale selection',
    (tester) async {
      final core = _MockCore();
      when(() => core.getProxyDefinition('N0')).thenAnswer(
        (_) async => {
          'name': 'N0',
          'type': 'trojan',
          'server': '127.0.0.1',
          'port': 443,
        },
      );
      when(() => core.getProxyDefinition('N1')).thenAnswer(
        (_) async => {
          'name': 'N1',
          'type': 'trojan',
          'server': '127.0.0.1',
          'port': 443,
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
          chains: ['N1'],
          delay: 120,
          coreEpoch: 1,
          routeVersion: 1,
        ),
      );
      stubConnections(
        core,
        () => [
          liveConnection(
            'N1',
            // Non-routable on purpose: the probe dials the live remote
            // address for its delay, and a routable address blackholes in
            // sandboxed CI past the harness window.
            '198.18.0.9',
          ),
        ],
      );
      await pumpProbingCard(
        tester,
        core: core,
        selected: const {'G0': 'N0'},
        group: const Group(
          type: GroupType.Selector,
          name: 'G0',
          hidden: false,
          all: [
            Proxy(name: 'N0', type: 'ss'),
            Proxy(name: 'N1', type: 'ss'),
          ],
        ),
      );
      await tester.ensureVisible(find.byType(NetworkDetectionCard));
      await tester.pump();

      expect(inCard(find.text('Relay')), findsOneWidget);
      expect(inCard(find.textContaining('N1')), findsOneWidget);
      expect(inCard(find.textContaining('N0')), findsNothing);
      expect(inCard(find.text('9.9.***.***')), findsOneWidget);
    },
  );

  testWidgets('switching the selected node re-probes without a refresh', (
    tester,
  ) async {
    final core = _MockCore();
    const definitions = {
      'N0': {'name': 'N0', 'type': 'trojan', 'server': '127.0.0.1'},
      'N1': {'name': 'N1', 'type': 'trojan', 'server': '127.0.0.1'},
    };
    when(() => core.getProxyDefinition(any())).thenAnswer(
      (invocation) async =>
          definitions[invocation.positionalArguments.single as String],
    );
    when(() => core.outboundIp(any())).thenAnswer((invocation) async {
      final params = invocation.positionalArguments.single as OutboundIpParams;
      final query = params.proxyName == 'N1' ? '2.2.2.2' : '1.1.1.1';
      return OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"$query",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: [params.proxyName],
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      );
    });
    stubNoLiveConnections(core);
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'N0'},
      group: const Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        all: [
          Proxy(name: 'N0', type: 'ss'),
          Proxy(name: 'N1', type: 'ss'),
        ],
      ),
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.textContaining('N0')), findsOneWidget);
    expect(inCard(find.text('1.1.***.***')), findsOneWidget);

    await tester.runAsync(() async {
      // updateOverrides replaces the whole list: same providers, same
      // count, only the selection changes.
      container.updateOverrides([
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        isStartProvider.overrideWithValue(true),
        selectedMapProvider.overrideWithValue(const {'G0': 'N1'}),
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
      ]);
      await tester.pump();
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();
    });
    await tester.pump();

    expect(inCard(find.textContaining('N1')), findsOneWidget);
    expect(inCard(find.text('2.2.***.***')), findsOneWidget);
    expect(inCard(find.text('1.1.***.***')), findsNothing);
  });

  testWidgets('a core restart with a new leaf drops the stale snapshot', (
    tester,
  ) async {
    final core = _MockCore();
    var leaf = 'N0';
    when(() => core.getProxyDefinition('N0')).thenAnswer(
      (_) async => {
        'name': 'N0',
        'type': 'trojan',
        'server': '127.0.0.1',
        'port': 443,
      },
    );
    when(() => core.getProxyDefinition('N1')).thenAnswer(
      (_) async => {
        'name': 'N1',
        'type': 'trojan',
        'server': '127.0.0.1',
        'port': 443,
      },
    );
    when(() => core.outboundIp(any())).thenAnswer((invocation) async {
      final params = invocation.positionalArguments.single as OutboundIpParams;
      final query = params.proxyName == 'N1' ? '2.2.2.2' : '1.1.1.1';
      return OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"$query",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: [params.proxyName],
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      );
    });
    stubConnections(
      core,
      () => [
        liveConnection(
          leaf,
          // Non-routable on purpose: see the stale-selection test.
          '198.18.0.9',
        ),
      ],
    );
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'N0'},
      stubRouteTracker: false,
      group: const Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        all: [
          Proxy(name: 'N0', type: 'ss'),
          Proxy(name: 'N1', type: 'ss'),
        ],
      ),
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.textContaining('N0')), findsOneWidget);
    expect(inCard(find.text('1.1.***.***')), findsOneWidget);

    leaf = 'N1';
    await tester.runAsync(() async {
      // A core restart reaches the card as a route snapshot, the same way
      // the real tracker reports it — not as an override replacement.
      container
          .read(routeTrackerProvider.notifier)
          .applySnapshot(
            const RouteSnapshot(coreEpoch: 2, routeVersion: 2, running: true),
          );
      await tester.pump();
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();
      // The epoch change first re-derives the leaf, then probes it; the
      // probe itself dials the live entry address, so settle again.
      await Future<void>.delayed(const Duration(seconds: 2));
      await tester.pump();
    });
    await tester.pump();

    expect(inCard(find.textContaining('N1')), findsOneWidget);
    expect(inCard(find.text('2.2.***.***')), findsOneWidget);
    expect(inCard(find.text('1.1.***.***')), findsNothing);
  });

  testWidgets('direct mode shows the empty state, back to rule re-probes', (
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
            '{"status":"success","query":"1.1.1.1",'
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

    expect(inCard(find.text('1.1.***.***')), findsOneWidget);

    await tester.runAsync(() async {
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.direct));
      await tester.pump();
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();
    });
    await tester.pump();

    expect(
      inCard(find.text('Direct outbound — no node chain')),
      findsOneWidget,
    );
    expect(inCard(find.text('1.1.***.***')), findsNothing);

    await tester.runAsync(() async {
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      await tester.pump();
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();
    });
    await tester.pump();

    expect(inCard(find.text('1.1.***.***')), findsOneWidget);
    expect(inCard(find.text('Direct outbound — no node chain')), findsNothing);
  });

  testWidgets('tapping an entry row opens its detail sheet', (tester) async {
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
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'N0'},
      httpBody:
          '{"status":"success","query":"127.0.0.1","country":"China",'
          '"countryCode":"CN","regionName":"Guangdong","city":"Guangzhou",'
          '"isp":"CHINANET","org":"CHINANET",'
          '"as":"AS4134 CHINANET-BACKBONE","lat":23.1291,"lon":113.2644,'
          '"timezone":"Asia/Shanghai"}',
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.textContaining('中国电信')), findsOneWidget);
    expect(inCard(find.textContaining('Guangzhou')), findsNothing);

    await tester.tap(inCard(find.text('127.0.***.***')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Carrier'), findsOneWidget);
    expect(find.textContaining('中国电信'), findsWidgets);
    expect(find.textContaining('AS4134'), findsOneWidget);
    expect(find.text('23.1291'), findsOneWidget);
    expect(find.text('113.2644'), findsOneWidget);
    expect(find.text('Asia/Shanghai'), findsOneWidget);
    expect(find.text('ip-api.com'), findsOneWidget);
    expect(find.text('127.0.0.1'), findsNothing);
  });

  testWidgets('a direct node behind a direct selection still shows its data', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getProxyDefinition('N0')).thenAnswer(
      (_) async => {'name': 'N0', 'type': 'trojan', 'server': '198.18.0.9'},
    );
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"198.18.0.9",'
            '"country":"Singapore","countryCode":"SG",'
            '"regionName":"Singapore","city":"Singapore",'
            '"as":"AS3758 StarHub","org":"StarHub"}',
        chains: ['N0'],
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    stubConnections(
      core,
      () => [
        liveConnection(
          'N0',
          // Non-routable on purpose: the probe dials the live remote
          // address for its delay, and a routable address blackholes in
          // sandboxed CI past the harness window.
          '198.18.0.9',
        ),
      ],
    );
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
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.text('Direct')), findsOneWidget);
    expect(inCard(find.text('198.18.***.***')), findsWidgets);
    expect(inCard(find.text('Direct outbound — no node chain')), findsNothing);

    await tester.tap(find.text('Exit'));
    await tester.pump();
    expect(inCard(find.text('198.18.***.***')), findsOneWidget);
    expect(find.text('120ms'), findsOneWidget);
  });

  testWidgets('an idle direct selection follows the node the rules route to', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getProxyDefinition('N0')).thenAnswer(
      (_) async => {'name': 'N0', 'type': 'trojan', 'server': '198.18.0.9'},
    );
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"198.18.0.9",'
            '"country":"Singapore","countryCode":"SG",'
            '"regionName":"Singapore","city":"Singapore",'
            '"as":"AS3758 StarHub","org":"StarHub"}',
        chains: ['N0'],
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    stubNoLiveConnections(core);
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
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.text('Direct')), findsOneWidget);
    expect(inCard(find.text('198.18.***.***')), findsWidgets);
    expect(inCard(find.text('Direct outbound — no node chain')), findsNothing);
  });

  testWidgets('an idle stale selection follows the node the rules route to', (
    tester,
  ) async {
    final core = _MockCore();
    const definitions = {
      'N0': {'name': 'N0', 'type': 'trojan', 'server': '127.0.0.1'},
      'N1': {'name': 'N1', 'type': 'trojan', 'server': '127.0.0.1'},
    };
    when(() => core.getProxyDefinition(any())).thenAnswer(
      (invocation) async =>
          definitions[invocation.positionalArguments.single as String],
    );
    when(() => core.outboundIp(any())).thenAnswer((invocation) async {
      final params = invocation.positionalArguments.single as OutboundIpParams;
      final query = params.proxyName == 'N1' ? '2.2.2.2' : '1.1.1.1';
      final chains = params.proxyName.isEmpty
          ? const ['N1']
          : [params.proxyName];
      return OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"$query",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: chains,
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      );
    });
    stubNoLiveConnections(core);
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'N0'},
      group: const Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        all: [
          Proxy(name: 'N0', type: 'ss'),
          Proxy(name: 'N1', type: 'ss'),
        ],
      ),
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.textContaining('N1')), findsOneWidget);
    expect(inCard(find.text('2.2.***.***')), findsOneWidget);
    expect(inCard(find.textContaining('N0')), findsNothing);
    expect(inCard(find.text('1.1.***.***')), findsNothing);
  });

  testWidgets('a routed probe that answers direct keeps the empty state', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"1.1.1.1",'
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
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(
      inCard(find.text('Direct outbound — no node chain')),
      findsOneWidget,
    );
    // No definition fetch: the empty state comes from the routed probe
    // answering DIRECT, not from probing a node. The routed-probe call
    // count is not asserted: the Core mock is shared with the
    // status/outbound cards, which probe the same unpinned route, so an
    // exact count cannot be attributed to this card.
    verifyNever(() => core.getProxyDefinition(any()));
  });

  testWidgets('a pre-switch connection stops winning after a pick change', (
    tester,
  ) async {
    final core = _MockCore();
    const definitions = {
      'N0': {'name': 'N0', 'type': 'trojan', 'server': '127.0.0.1'},
      'N1': {'name': 'N1', 'type': 'trojan', 'server': '127.0.0.1'},
    };
    when(() => core.getProxyDefinition(any())).thenAnswer(
      (invocation) async =>
          definitions[invocation.positionalArguments.single as String],
    );
    when(() => core.outboundIp(any())).thenAnswer((invocation) async {
      final params = invocation.positionalArguments.single as OutboundIpParams;
      final query = params.proxyName == 'N1' ? '2.2.2.2' : '1.1.1.1';
      final chains = params.proxyName.isEmpty
          ? const ['N1']
          : [params.proxyName];
      return OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"$query",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: chains,
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      );
    });
    stubConnections(
      core,
      () => [
        TrackerInfo(
          id: 'c-old',
          start: DateTime.now().subtract(const Duration(hours: 1)),
          metadata: const Metadata(
            network: 'tcp',
            remoteDestination: '198.18.0.9',
          ),
          chains: const ['N0'],
          rule: 'MATCH',
          rulePayload: '',
        ),
      ],
    );
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'N0'},
      stubRouteTracker: false,
      group: const Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        all: [
          Proxy(name: 'N0', type: 'ss'),
          Proxy(name: 'N1', type: 'ss'),
        ],
      ),
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.textContaining('N0')), findsOneWidget);
    expect(inCard(find.text('1.1.***.***')), findsOneWidget);

    await tester.runAsync(() async {
      container.updateOverrides([
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        isStartProvider.overrideWithValue(true),
        selectedMapProvider.overrideWithValue(const {'G0': 'N1'}),
      ]);
      // A pick reaches the card as a RouteTracker pick, the same way the
      // real pick action reports it — not as an override replacement,
      // which never rebuilds the tracker state.
      container.read(routeTrackerProvider.notifier).markPicked();
      await tester.pump();
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();
    });
    await tester.pump();

    expect(inCard(find.textContaining('N1')), findsOneWidget);
    expect(inCard(find.text('2.2.***.***')), findsOneWidget);
    expect(inCard(find.textContaining('N0')), findsNothing);
    expect(inCard(find.text('1.1.***.***')), findsNothing);
  });

  testWidgets('a switch that resets connections follows the new node', (
    tester,
  ) async {
    final core = _MockCore();
    const definitions = {
      'N0': {'name': 'N0', 'type': 'trojan', 'server': '127.0.0.1'},
      'N1': {'name': 'N1', 'type': 'trojan', 'server': '127.0.0.1'},
    };
    when(() => core.getProxyDefinition(any())).thenAnswer(
      (invocation) async =>
          definitions[invocation.positionalArguments.single as String],
    );
    when(() => core.outboundIp(any())).thenAnswer((invocation) async {
      final params = invocation.positionalArguments.single as OutboundIpParams;
      final query = params.proxyName == 'N1' ? '2.2.2.2' : '1.1.1.1';
      final chains = params.proxyName.isEmpty
          ? const ['N1']
          : [params.proxyName];
      return OutboundIpResult(
        url: 'http://ip-api.com/json',
        body:
            '{"status":"success","query":"$query",'
            '"country":"United States","countryCode":"US",'
            '"regionName":"California","city":"Los Angeles",'
            '"as":"AS1234 Example","org":"Example"}',
        chains: chains,
        delay: 120,
        coreEpoch: 1,
        routeVersion: 1,
      );
    });
    var connections = [liveConnection('N0', '198.18.0.9')];
    stubConnections(core, () => connections);
    await pumpProbingCard(
      tester,
      core: core,
      selected: const {'G0': 'N0'},
      stubRouteTracker: false,
      group: const Group(
        type: GroupType.Selector,
        name: 'G0',
        hidden: false,
        all: [
          Proxy(name: 'N0', type: 'ss'),
          Proxy(name: 'N1', type: 'ss'),
        ],
      ),
    );
    await tester.ensureVisible(find.byType(NetworkDetectionCard));
    await tester.pump();

    expect(inCard(find.textContaining('N0')), findsOneWidget);
    expect(inCard(find.text('1.1.***.***')), findsOneWidget);

    await tester.runAsync(() async {
      connections = [];
      // The switch happens in another group: the fallback group's
      // selection still names the old node, only the pick counter
      // moves, and the reset connections leave the list empty. The pick
      // is reported through the real RouteTracker, the same way the
      // pick action reports it.
      container.updateOverrides([
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        isStartProvider.overrideWithValue(true),
        selectedMapProvider.overrideWithValue(const {'G0': 'N0'}),
      ]);
      container.read(routeTrackerProvider.notifier).markPicked();
      await tester.pump();
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();
    });
    await tester.pump();

    expect(inCard(find.textContaining('N1')), findsOneWidget);
    expect(inCard(find.text('2.2.***.***')), findsOneWidget);
    expect(inCard(find.textContaining('N0')), findsNothing);
    expect(inCard(find.text('1.1.***.***')), findsNothing);
  });
}
