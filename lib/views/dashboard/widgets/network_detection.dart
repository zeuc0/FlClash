import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_detection.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'card.dart';

enum _DetectionTab { exit, entry, chain }

typedef _DetectionKey = ({
  String leaf,
  String fallbackLeaf,
  Mode mode,
  int picks,
  DetectionGeoSource source,
  int refreshTick,
  int coreEpoch,
  int routeVersion,
  int hostEpoch,
  bool proxied,
  bool isStart,
});

class _DetectionSnapshot {
  const _DetectionSnapshot({
    required this.leafName,
    required this.hops,
    required this.entry,
    required this.landing,
    required this.landingDelayMs,
    required this.coreEpoch,
    required this.routeVersion,
    required this.hostEpoch,
  });

  final String leafName;
  final List<DetectionHop> hops;
  final DetectionEntry entry;
  final DetectionGeo? landing;
  final int? landingDelayMs;
  final int coreEpoch;
  final int routeVersion;
  final int hostEpoch;

  DetectionPath get path => detectionPath(entry.ip, landing?.ip);
}

class NetworkDetectionCard extends ConsumerStatefulWidget {
  const NetworkDetectionCard({super.key});

  @override
  ConsumerState<NetworkDetectionCard> createState() =>
      _NetworkDetectionCardState();
}

class _NetworkDetectionCardState extends ConsumerState<NetworkDetectionCard> {
  final _runner = NetworkDetectionRunner();
  var _tab = _DetectionTab.chain;
  var _maskIp = true;
  var _source = DetectionGeoSource.auto;
  var _probing = false;
  var _refreshTick = 0;
  var _runId = 0;
  RouteTracker? _routeTracker;
  Timer? _leafTimer;
  String? _effectiveLeaf;
  DateTime? _routeFloor;
  ({int coreEpoch, Mode mode, int picks, bool proxied})? _routeIdentity;
  ({
    int coreEpoch,
    int routeVersion,
    int picks,
    Mode mode,
    bool proxied,
    String? leaf,
  })?
  _routedLeafCache;
  _DetectionKey? _scheduledKey;
  _DetectionKey? _probedKey;
  _DetectionSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _routeTracker = ref.read(routeTrackerProvider.notifier);
    _routeTracker?.attach();
    unawaited(_loadSettings());
    _leafTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_syncEffectiveLeaf()),
    );
  }

  @override
  void dispose() {
    _runId++;
    _leafTimer?.cancel();
    _routeTracker?.detach();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final maskIp = await preferences.getDetectionMaskIp();
    final source = DetectionGeoSource.byId(
      await preferences.getDetectionSourceId(),
    );
    if (!mounted) return;
    if (maskIp != _maskIp || source != _source) {
      setState(() {
        _maskIp = maskIp;
        _source = source;
      });
    }
  }

  Future<void> _run(_DetectionKey key) async {
    if (!mounted) return;
    _scheduledKey = null;
    _probedKey = key;
    final runId = ++_runId;
    if (_probing) {
      setState(() => _probing = false);
    }
    final derived = await _deriveEffectiveLeaf();
    if (!_isCurrent(runId)) return;
    if (derived != key.leaf) {
      setState(() => _effectiveLeaf = derived);
      return;
    }
    final leafName = key.leaf;
    if (leafName.isEmpty || _isDirectLeaf(leafName)) {
      setState(() {
        _snapshot = null;
        _probing = false;
      });
      return;
    }
    if (!key.isStart) {
      setState(() {
        _snapshot = _DetectionSnapshot(
          leafName: leafName,
          hops: [DetectionHop(name: leafName)],
          entry: DetectionEntry(name: leafName),
          landing: null,
          landingDelayMs: null,
          coreEpoch: key.coreEpoch,
          routeVersion: key.routeVersion,
          hostEpoch: key.hostEpoch,
        );
        _probing = false;
      });
      return;
    }
    setState(() => _probing = true);
    final hops = await _resolveHops(leafName);
    if (!_isCurrent(runId)) return;
    final liveIp = await _readLiveEntryIp(leafName);
    if (!_isCurrent(runId)) return;
    var entry = await _runner.probeEntry(entryHopOf(hops), liveIp: liveIp);
    if (!_isCurrent(runId)) return;
    final landing = await _probeLanding(key);
    if (!_isCurrent(runId)) return;
    DetectionGeo? landingGeo;
    if (validateLandingChains(landing.chains, leafName)) {
      landingGeo = landing.geo;
    }
    if (landingGeo != null &&
        entry.ip != null &&
        sameIp(landingGeo.ip, entry.ip)) {
      entry = DetectionEntry(
        name: entry.name,
        type: entry.type,
        server: entry.server,
        port: entry.port,
        ip: entry.ip,
        delayMs: entry.delayMs,
        geo: landingGeo,
        unconfirmed: entry.unconfirmed,
      );
    } else {
      final geo = await _runner.probeEntryGeo(entry.ip, key.source);
      if (!_isCurrent(runId)) return;
      entry = DetectionEntry(
        name: entry.name,
        type: entry.type,
        server: entry.server,
        port: entry.port,
        ip: entry.ip,
        delayMs: entry.delayMs,
        geo: geo,
        unconfirmed: entry.unconfirmed,
      );
    }
    setState(() {
      _snapshot = _DetectionSnapshot(
        leafName: leafName,
        hops: hops,
        entry: entry,
        landing: landingGeo,
        landingDelayMs: landingGeo == null ? null : landing.delayMs,
        coreEpoch: key.coreEpoch,
        routeVersion: key.routeVersion,
        hostEpoch: key.hostEpoch,
      );
      _probing = false;
    });
  }

  bool _isDirectLeaf(String leaf) =>
      leaf == RuleTarget.DIRECT.value || leaf == RuleTarget.REJECT.value;

  /// The group whose selection the card falls back to when no connection
  /// carries traffic: the GLOBAL group in global mode, else the profile's
  /// current group, else the first group.
  String? _fallbackGroupName(
    Mode mode,
    List<Group> groups,
    String? currentGroupName,
  ) {
    if (mode == Mode.global &&
        groups.any((group) => group.name == GroupName.GLOBAL.name)) {
      return GroupName.GLOBAL.name;
    }
    return currentGroupName ?? (groups.isEmpty ? null : groups.first.name);
  }

  String _fallbackLeaf() {
    final mode = ref.read(patchClashConfigProvider).mode;
    if (mode == Mode.direct) return RuleTarget.DIRECT.value;
    final groups = ref.read(groupsProvider);
    final groupName = _fallbackGroupName(
      mode,
      groups,
      ref.read(
        currentProfileProvider.select((profile) => profile?.currentGroupName),
      ),
    );
    if (groupName == null) return '';
    return ref.read(realSelectedProxyStateProvider(groupName)).proxyName;
  }

  /// The node the traffic actually uses: the dialed leaf of the newest
  /// connection carrying proxied traffic, else the leaf the Core routes
  /// the probe hosts to, else the selected node. Direct mode, a
  /// stopped Core, and an empty selection answer the selection without
  /// reading anything: with no Core or no selection there is nothing
  /// to derive from, and a Core call would wait on a transport that
  /// never answers.
  Future<String> _deriveEffectiveLeaf({bool probeRouted = true}) async {
    final mode = ref.read(patchClashConfigProvider).mode;
    final fallback = _fallbackLeaf();
    if (fallback.isEmpty || mode == Mode.direct || !ref.read(isStartProvider)) {
      return fallback;
    }
    final core = ref.read(coreHandlerProvider);
    String? leaf;
    try {
      leaf = await core.getConnectionsWith(
        (infos) => pickEffectiveLeaf(
          infos.map(
            (info) => (
              chains: info.chains,
              remoteDestination: info.metadata.remoteDestination,
              isActive: info.isActive,
              start: info.start,
            ),
          ),
          since: _routeFloor,
        ),
      );
    } catch (_) {
      leaf = null;
    }
    if (leaf != null) return leaf;
    if (probeRouted) {
      final routed = await _probeRoutedLeaf();
      if (routed != null) return routed;
    }
    return fallback;
  }

  /// The leaf the Core itself picks for the probe hosts when no
  /// connection carries traffic: an unpinned probe routed by the rules,
  /// whose dialed chain head is the node in use. Cached per route state
  /// so an idle card does not probe on every run.
  Future<String?> _probeRoutedLeaf() async {
    final route = ref.read(routeTrackerProvider);
    final mode = ref.read(patchClashConfigProvider).mode;
    final cache = _routedLeafCache;
    if (cache != null &&
        cache.coreEpoch == route.coreEpoch &&
        cache.routeVersion == route.routeVersion &&
        cache.picks == route.picks &&
        cache.mode == mode &&
        cache.proxied == route.proxied) {
      return cache.leaf;
    }
    String? leaf;
    try {
      final result = await ref
          .read(coreHandlerProvider)
          .outboundIp(
            OutboundIpParams(
              proxyName: '',
              urls: landingUrls(_source),
              timeout: outboundIpTimeoutDuration.inMilliseconds,
            ),
          );
      final head = result.chains.isEmpty ? null : result.chains.first;
      leaf = head != null && head.isNotEmpty && !_isDirectLeaf(head)
          ? head
          : null;
    } catch (_) {
      leaf = null;
    }
    _routedLeafCache = (
      coreEpoch: route.coreEpoch,
      routeVersion: route.routeVersion,
      picks: route.picks,
      mode: mode,
      proxied: route.proxied,
      leaf: leaf,
    );
    return leaf;
  }

  /// Re-derives the effective leaf on a slow tick so the card follows a
  /// node switch that no selection or route change announced.
  Future<void> _syncEffectiveLeaf() async {
    if (!mounted || _probing) return;
    if (!ref.read(isStartProvider) || !ref.read(appVisibleProvider)) return;
    final leaf = await _deriveEffectiveLeaf(probeRouted: false);
    if (!mounted) return;
    if (leaf != _effectiveLeaf) {
      setState(() => _effectiveLeaf = leaf);
    }
  }

  /// The address the leaf's newest connection actually dialed, if any: the
  /// resolved config address as observed, which wins over a fresh lookup.
  Future<String?> _readLiveEntryIp(String leafName) async {
    final core = ref.read(coreHandlerProvider);
    try {
      return await core.getConnectionsWith(
        (infos) => pickLiveEntryIp(
          infos.map(
            (info) => (
              chains: info.chains,
              remoteDestination: info.metadata.remoteDestination,
              isActive: info.isActive,
              start: info.start,
            ),
          ),
          leafName,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  bool _isCurrent(int runId) => mounted && runId == _runId;

  Future<List<DetectionHop>> _resolveHops(String leafName) async {
    final core = ref.read(coreHandlerProvider);
    Future<Map<String, dynamic>?> fetch(String name) async {
      try {
        return await core.getProxyDefinition(name);
      } catch (_) {
        return null;
      }
    }

    try {
      return await resolveChain(fetch, leafName);
    } catch (_) {
      return [DetectionHop(name: leafName)];
    }
  }

  Future<({DetectionGeo? geo, int? delayMs, List<String> chains})>
  _probeLanding(_DetectionKey key) async {
    if (!key.isStart) {
      return (geo: null, delayMs: null, chains: const <String>[]);
    }
    final core = ref.read(coreHandlerProvider);
    try {
      final result = await core.outboundIp(
        OutboundIpParams(
          proxyName: key.leaf,
          urls: landingUrls(key.source),
          timeout: outboundIpTimeoutDuration.inMilliseconds,
        ),
      );
      if (result.error != null || result.body.isEmpty) {
        return (geo: null, delayMs: null, chains: result.chains);
      }
      return (
        geo: parseProxiedGeo(result.url, result.body),
        delayMs: result.delay > 0 ? result.delay : null,
        chains: result.chains,
      );
    } catch (_) {
      return (geo: null, delayMs: null, chains: const <String>[]);
    }
  }

  void _openSettings() {
    unawaited(
      showNestedSheet<void>(
        context,
        builder: (_) => _DetectionSettingsSheet(
          maskIp: _maskIp,
          source: _source,
          onMaskIpChanged: (value) {
            setState(() => _maskIp = value);
            unawaited(preferences.setDetectionMaskIp(value));
          },
          onSourceChanged: (value) {
            setState(() => _source = value);
            unawaited(preferences.setDetectionSourceId(value.id));
          },
        ),
      ),
    );
  }

  void _openGeoDetail({
    required String title,
    required DetectionGeo? geo,
    required String? ip,
    required List<(String, String)> extra,
  }) {
    final localizations = context.appLocalizations;
    final rows = <(String, String)>[
      ...extra,
      (
        localizations.outboundIp,
        ip == null ? '—' : maskIp(ip, masked: _maskIp),
      ),
    ];
    if (geo != null) {
      final carrier = chineseCarrierName(geo);
      final original = geo.isp ?? geo.org;
      final carrierValue = carrier == null
          ? original
          : original == null || original.toLowerCase() == carrier.toLowerCase()
          ? carrier
          : '$carrier ($original)';
      final org = geo.org;
      rows.addAll([
        (
          localizations.networkDetectionRegion,
          chineseCountryName(geo.country, geo.countryCode) ??
              geo.country ??
              geo.countryCode ??
              '—',
        ),
        (
          localizations.networkDetectionCity,
          chineseCityName(geo.city) ?? geo.city ?? '—',
        ),
        if (carrierValue != null)
          (localizations.networkDetectionCarrier, carrierValue),
        if (org != null && org != geo.isp) (localizations.ipOrganization, org),
        if (geo.asn != null)
          (
            localizations.networkDetectionAsName,
            'AS${geo.asn}${geo.asName != null ? ' ${geo.asName}' : ''}',
          ),
        if (geo.latitude != null)
          (localizations.networkDetectionLatitude, '${geo.latitude}'),
        if (geo.longitude != null)
          (localizations.networkDetectionLongitude, '${geo.longitude}'),
        if (geo.timezone != null)
          (localizations.networkDetectionTimezone, geo.timezone!),
        if (geo.sourceName != null)
          (localizations.networkDetectionSource, geo.sourceName!),
      ]);
    }
    unawaited(
      showNestedSheet<void>(
        context,
        builder: (_) => _GeoDetailSheet(title: title, rows: rows),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = ref.watch(routeTrackerProvider);
    final isStart = ref.watch(isStartProvider);
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    final groups = ref.watch(groupsProvider);
    final groupName =
        ref.watch(
          currentProfileProvider.select((profile) => profile?.currentGroupName),
        ) ??
        (groups.isEmpty ? null : groups.first.name);
    final fallbackGroup = _fallbackGroupName(mode, groups, groupName);
    final fallbackLeaf = mode == Mode.direct
        ? RuleTarget.DIRECT.value
        : ref
              .watch(realSelectedProxyStateProvider(fallbackGroup ?? ''))
              .proxyName;
    final leaf = _effectiveLeaf ?? fallbackLeaf;
    final key = (
      leaf: leaf,
      fallbackLeaf: fallbackLeaf,
      mode: mode,
      picks: route.picks,
      source: _source,
      refreshTick: _refreshTick,
      coreEpoch: route.coreEpoch,
      routeVersion: route.routeVersion,
      hostEpoch: route.hostEpoch,
      proxied: route.proxied,
      isStart: isStart,
    );
    final routeIdentity = (
      coreEpoch: route.coreEpoch,
      mode: mode,
      picks: route.picks,
      proxied: route.proxied,
    );
    if (_routeIdentity != null && routeIdentity != _routeIdentity) {
      _routeFloor = DateTime.now();
    }
    _routeIdentity = routeIdentity;
    if (key != _probedKey && _scheduledKey != key) {
      _scheduledKey = key;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run(key)));
    }
    final localizations = context.appLocalizations;
    final snapshot = _snapshot;
    final stale =
        snapshot != null &&
        (snapshot.coreEpoch != route.coreEpoch ||
            snapshot.routeVersion != route.routeVersion ||
            snapshot.hostEpoch != route.hostEpoch);
    final flag = flagEmoji(snapshot?.landing?.countryCode);
    final title = flag == null
        ? localizations.networkDetection
        : '$flag ${localizations.networkDetection}';
    final groupMembers = {
      for (final group in groups)
        group.name: [for (final proxy in group.all) proxy.name],
    };
    return DashboardCard(
      semanticLabel: localizations.networkDetection,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          DashboardCardHeader(
            title: title,
            leading: [
              if (snapshot != null)
                DashboardChip(
                  label: switch (snapshot.path) {
                    DetectionPath.relay => localizations.networkDetectionRelay,
                    DetectionPath.direct => localizations.direct,
                    DetectionPath.unconfirmed =>
                      localizations.networkDetectionUnconfirmed,
                  },
                  tone: snapshot.path == DetectionPath.relay
                      ? DashboardChipTone.ok
                      : DashboardChipTone.idle,
                ),
            ],
            trailing: [
              DashboardIconButton(
                glyph: AppGlyphs.refresh,
                tooltip: localizations.retry,
                onPressed: _probing
                    ? null
                    : () => setState(() => _refreshTick++),
              ),
              DashboardIconButton(
                glyph: AppGlyphs.settings,
                tooltip: localizations.settings,
                onPressed: _openSettings,
              ),
            ],
          ),
          ConnectedButtonGroup(
            children: [
              for (final (index, tab) in _DetectionTab.values.indexed)
                Expanded(
                  child: ConnectedButton(
                    selected: tab == _tab,
                    first: index == 0,
                    last: index == _DetectionTab.values.length - 1,
                    outer: 18,
                    inner: 10,
                    background: DashboardColors.of(context).tone,
                    semanticLabel: _tabLabel(context, tab),
                    onTap: () => setState(() => _tab = tab),
                    builder: (foreground) => SizedBox(
                      height: 36,
                      child: Center(
                        child: Text(
                          _tabLabel(context, tab),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote
                              .of(context, emphasized: true)
                              .copyWith(color: foreground),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          _buildBody(context, leaf, snapshot, groupMembers, isStart, stale),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    String leafName,
    _DetectionSnapshot? snapshot,
    Map<String, List<String>> groupMembers,
    bool isStart,
    bool stale,
  ) {
    final localizations = context.appLocalizations;
    if (leafName.isEmpty) {
      return Text(
        localizations.networkDetectionNoProxy,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DashboardText.label(context),
      );
    }
    if (_isDirectLeaf(leafName)) {
      return Text(
        localizations.networkDetectionDirect,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DashboardText.label(context),
      );
    }
    if (snapshot == null || stale) {
      if (_probing || stale) {
        final style = _valueStyle(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            SkeletonText(width: 220, style: style),
            SkeletonText(width: 180, style: style),
            SkeletonText(width: 200, style: style),
          ],
        );
      }
      return Text(
        localizations.serviceFailed,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DashboardText.label(context),
      );
    }
    return switch (_tab) {
      _DetectionTab.chain => _chainBody(
        context,
        snapshot,
        groupMembers,
        isStart,
      ),
      _DetectionTab.entry => _entryBody(context, snapshot),
      _DetectionTab.exit => _exitBody(context, snapshot, isStart),
    };
  }

  Widget _chainBody(
    BuildContext context,
    _DetectionSnapshot snapshot,
    Map<String, List<String>> groupMembers,
    bool isStart,
  ) {
    final localizations = context.appLocalizations;
    final ordered = physicalHopOrder(snapshot.hops);
    final children = <Widget>[
      _ChainRow(
        glyph: AppGlyphs.target,
        lineBelow: true,
        child: _TappableRow(
          label: localizations.networkDetectionEntry,
          onTap: () => _openGeoDetail(
            title: localizations.networkDetectionEntry,
            geo: snapshot.entry.geo,
            ip: snapshot.entry.ip,
            extra: [
              (localizations.networkDetectionNode, snapshot.entry.name),
              if (snapshot.entry.server != null)
                (
                  localizations.server,
                  '${snapshot.entry.server}${snapshot.entry.port != null ? ':${snapshot.entry.port}' : ''}',
                ),
              if (snapshot.entry.delayMs != null)
                (localizations.delay, '${snapshot.entry.delayMs}ms'),
            ],
          ),
          child: _entryLine(context, snapshot),
        ),
      ),
    ];
    for (final hop in ordered.skip(1)) {
      children.add(
        _ChainRow(
          glyph: AppGlyphs.link,
          lineBelow: true,
          child: _relayLine(context, hop, groupNameOf(groupMembers, hop.name)),
        ),
      );
    }
    children.add(
      _ChainRow(
        glyph: AppGlyphs.language,
        lineBelow: false,
        child: _TappableRow(
          label: localizations.networkDetectionExit,
          onTap: () => _openGeoDetail(
            title: localizations.networkDetectionExit,
            geo: snapshot.landing,
            ip: snapshot.landing?.ip,
            extra: [
              if (snapshot.landingDelayMs != null)
                (localizations.delay, '${snapshot.landingDelayMs}ms'),
            ],
          ),
          child: _landingLine(context, snapshot, isStart),
        ),
      ),
    );
    return Column(spacing: 10, children: children);
  }

  Widget _entryLine(BuildContext context, _DetectionSnapshot snapshot) {
    final localizations = context.appLocalizations;
    final entry = snapshot.entry;
    final address = entry.ip != null
        ? maskIp(entry.ip!, masked: _maskIp)
        : entry.server ?? entry.name;
    final display = entry.delayMs == null
        ? address
        : '$address · ${entry.delayMs}ms';
    final geo = entry.geo;
    final subline = [
      entry.name,
      if (geo != null) ...[geoPlaceLabel(geo), geoCarrierLabel(geo)],
      if (entry.unconfirmed) localizations.networkDetectionUnconfirmed,
    ].whereType<String>().where((part) => part.isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        Row(
          children: [
            Text(
              '${localizations.networkDetectionEntry}：',
              style: _valueStyle(context),
            ),
            Expanded(
              child: Text(
                display,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _valueStyle(context),
              ),
            ),
          ],
        ),
        Text(
          subline,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: DashboardText.label(context),
        ),
      ],
    );
  }

  Widget _relayLine(BuildContext context, DetectionHop hop, String? groupName) {
    final localizations = context.appLocalizations;
    final labelStyle = DashboardText.label(context);
    final valueStyle = _valueStyle(context);
    return Text.rich(
      TextSpan(
        style: valueStyle,
        children: [
          TextSpan(
            text: '${localizations.networkDetectionRelay} · ',
            style: labelStyle,
          ),
          TextSpan(text: hop.name),
          if (groupName != null)
            TextSpan(text: ' · $groupName', style: labelStyle),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _landingLine(
    BuildContext context,
    _DetectionSnapshot snapshot,
    bool isStart,
  ) {
    final localizations = context.appLocalizations;
    final landing = snapshot.landing;
    final display = landing == null ? '—' : maskIp(landing.ip, masked: _maskIp);
    final geo = landing;
    final subline = geo == null
        ? isStart
              ? localizations.serviceFailed
              : localizations.notRunning
        : [
            geoPlaceLabel(geo),
            geoCarrierLabel(geo),
          ].whereType<String>().where((part) => part.isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        Row(
          children: [
            Text(
              '${localizations.networkDetectionExit}：',
              style: _valueStyle(context),
            ),
            Expanded(
              child: Text(
                display,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _valueStyle(context),
              ),
            ),
          ],
        ),
        if (subline.isNotEmpty)
          Text(
            subline,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: DashboardText.label(context),
          ),
      ],
    );
  }

  Widget _entryBody(BuildContext context, _DetectionSnapshot snapshot) {
    final localizations = context.appLocalizations;
    final entry = snapshot.entry;
    final server = entry.server;
    final ip = entry.ip;
    var serverValue = [
      if (server != null)
        '$server${entry.port != null ? ':${entry.port}' : ''}',
      if (ip != null && ip != server) '(${maskIp(ip, masked: _maskIp)})',
    ].join(' ');
    if (entry.unconfirmed) {
      final marker = localizations.networkDetectionUnconfirmed;
      serverValue = serverValue.isEmpty ? marker : '$serverValue · $marker';
    }
    final geo = entry.geo;
    final location = geo == null
        ? ''
        : [
            chineseCountryName(geo.country, geo.countryCode) ??
                geo.country ??
                geo.countryCode,
            chineseCityName(geo.city) ?? geo.city,
            geoCarrierLabel(geo),
          ].whereType<String>().where((part) => part.isNotEmpty).join(' · ');
    return Column(
      spacing: 8,
      children: [
        _detailRow(context, localizations.networkDetectionNode, entry.name),
        _detailRow(
          context,
          localizations.server,
          serverValue.isEmpty ? '—' : serverValue,
        ),
        _detailRow(
          context,
          localizations.protocol,
          entry.type.isEmpty ? '—' : entry.type,
        ),
        _detailRow(
          context,
          localizations.delay,
          entry.delayMs == null ? '—' : '${entry.delayMs}ms',
        ),
        _detailRow(
          context,
          localizations.networkDetectionLocation,
          location.isEmpty ? '—' : location,
        ),
      ],
    );
  }

  Widget _exitBody(
    BuildContext context,
    _DetectionSnapshot snapshot,
    bool isStart,
  ) {
    final localizations = context.appLocalizations;
    final landing = snapshot.landing;
    return Column(
      spacing: 8,
      children: [
        _detailRow(
          context,
          localizations.outboundIp,
          landing == null ? '—' : maskIp(landing.ip, masked: _maskIp),
        ),
        _detailRow(
          context,
          localizations.networkDetectionRegion,
          chineseCountryName(landing?.country, landing?.countryCode) ??
              landing?.country ??
              landing?.countryCode ??
              '—',
        ),
        _detailRow(
          context,
          localizations.networkDetectionCity,
          chineseCityName(landing?.city) ?? landing?.city ?? '—',
        ),
        _detailRow(
          context,
          'ASN',
          landing?.asn == null
              ? '—'
              : 'AS${landing?.asn}${landing?.asName != null ? ' ${landing?.asName}' : ''}',
        ),
        _detailRow(
          context,
          localizations.ipOrganization,
          landing == null ? '—' : geoCarrierLabel(landing) ?? '—',
        ),
        _detailRow(
          context,
          localizations.delay,
          !isStart || snapshot.landingDelayMs == null
              ? '—'
              : '${snapshot.landingDelayMs}ms',
        ),
      ],
    );
  }
}

TextStyle _valueStyle(BuildContext context) =>
    AppTextStyle.subheadline.of(context, emphasized: true).toTabular;

String _tabLabel(BuildContext context, _DetectionTab tab) {
  final localizations = context.appLocalizations;
  return switch (tab) {
    _DetectionTab.exit => localizations.networkDetectionExit,
    _DetectionTab.entry => localizations.networkDetectionEntry,
    _DetectionTab.chain => localizations.networkDetectionChain,
  };
}

Widget _detailRow(BuildContext context, String label, String value) {
  return Row(
    spacing: 12,
    children: [
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DashboardText.label(context),
      ),
      Expanded(
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: _valueStyle(context),
        ),
      ),
    ],
  );
}

class _TappableRow extends StatelessWidget {
  const _TappableRow({
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: child,
      ),
    );
  }
}

class _GeoDetailSheet extends StatelessWidget {
  const _GeoDetailSheet({required this.title, required this.rows});

  final String title;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: title,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in rows)
              Row(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: DashboardText.label(context)),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: _valueStyle(context),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _ChainRow extends StatelessWidget {
  const _ChainRow({
    required this.glyph,
    required this.lineBelow,
    required this.child,
  });

  final Glyph glyph;
  final bool lineBelow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = DashboardColors.of(context);
    // No LayoutBuilder below: IntrinsicHeight measures intrinsic dimensions.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                SizedBox.square(
                  dimension: 28,
                  child: Center(
                    child: GlyphIcon(
                      glyph,
                      size: 20,
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (lineBelow)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Container(width: 2, color: colors.tone2),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetectionSettingsSheet extends StatelessWidget {
  const _DetectionSettingsSheet({
    required this.maskIp,
    required this.source,
    required this.onMaskIpChanged,
    required this.onSourceChanged,
  });

  final bool maskIp;
  final DetectionGeoSource source;
  final ValueChanged<bool> onMaskIpChanged;
  final ValueChanged<DetectionGeoSource> onSourceChanged;

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    return Scaffold(
      title: localizations.networkDetection,
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DashboardSwitchRow(
              glyph: AppGlyphs.settings,
              title: localizations.networkDetectionMaskIp,
              subtitle: localizations.networkDetectionMaskIpDesc,
              value: maskIp,
              iconSize: 40,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              radius: DashboardCorner.block,
              onTap: () => onMaskIpChanged(!maskIp),
              onChanged: onMaskIpChanged,
            ),
            const SizedBox(height: 4),
            Text(
              localizations.networkDetectionSource,
              style: DashboardText.label(context),
            ),
            for (final option in DetectionGeoSource.values)
              DashboardBlock(
                radius: DashboardCorner.block,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                onTap: () => onSourceChanged(option),
                semanticLabel: _sourceLabel(context, option),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Text(
                        _sourceLabel(context, option),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DashboardText.rowTitle(context),
                      ),
                    ),
                    if (option == source)
                      GlyphIcon(
                        AppGlyphs.check,
                        size: 18,
                        color: colorScheme.primary,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _sourceLabel(BuildContext context, DetectionGeoSource source) {
  final localizations = context.appLocalizations;
  return switch (source) {
    DetectionGeoSource.auto => localizations.networkDetectionSourceAuto,
    DetectionGeoSource.ipApi => 'ip-api.com',
    DetectionGeoSource.ipSb => 'ip.sb',
  };
}
