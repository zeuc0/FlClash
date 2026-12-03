import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_detection.dart';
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
  });

  final String leafName;
  final List<DetectionHop> hops;
  final DetectionEntry entry;
  final DetectionGeo? landing;
  final int? landingDelayMs;

  bool get isRelay => hops.length > 1;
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
  _DetectionKey? _scheduledKey;
  _DetectionKey? _probedKey;
  _DetectionSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _routeTracker = ref.read(routeTrackerProvider.notifier);
    _routeTracker?.attach();
    unawaited(_loadSettings());
  }

  @override
  void dispose() {
    _runId++;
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
    final leafName = key.leaf;
    if (leafName.isEmpty) {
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
        );
        _probing = false;
      });
      return;
    }
    setState(() => _probing = true);
    final hops = await _resolveHops(leafName);
    if (!_isCurrent(runId)) return;
    final entry = await _runner.probeEntry(hops.first, source: key.source);
    if (!_isCurrent(runId)) return;
    final landing = await _probeLanding(key);
    if (!_isCurrent(runId)) return;
    setState(() {
      _snapshot = _DetectionSnapshot(
        leafName: leafName,
        hops: hops,
        entry: entry,
        landing: landing.geo,
        landingDelayMs: landing.delayMs,
      );
      _probing = false;
    });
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

  Future<({DetectionGeo? geo, int? delayMs})> _probeLanding(
    _DetectionKey key,
  ) async {
    if (!key.isStart) return (geo: null, delayMs: null);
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
        return (geo: null, delayMs: null);
      }
      return (
        geo: parseProxiedGeo(result.url, result.body),
        delayMs: result.delay > 0 ? result.delay : null,
      );
    } catch (_) {
      return (geo: null, delayMs: null);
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

  @override
  Widget build(BuildContext context) {
    final route = ref.watch(routeTrackerProvider);
    final isStart = ref.watch(isStartProvider);
    final groups = ref.watch(groupsProvider);
    final groupName =
        ref.watch(
          currentProfileProvider.select((profile) => profile?.currentGroupName),
        ) ??
        (groups.isEmpty ? null : groups.first.name);
    final leafName = ref
        .watch(realSelectedProxyStateProvider(groupName ?? ''))
        .proxyName;
    final key = (
      leaf: leafName,
      source: _source,
      refreshTick: _refreshTick,
      coreEpoch: route.coreEpoch,
      routeVersion: route.routeVersion,
      hostEpoch: route.hostEpoch,
      proxied: route.proxied,
      isStart: isStart,
    );
    if (key != _probedKey && _scheduledKey != key) {
      _scheduledKey = key;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run(key)));
    }
    final localizations = context.appLocalizations;
    final snapshot = _snapshot;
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
                  label: snapshot.isRelay
                      ? localizations.networkDetectionRelay
                      : localizations.direct,
                  tone: snapshot.isRelay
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
          _buildBody(context, leafName, snapshot, groupMembers, isStart),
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
  ) {
    final localizations = context.appLocalizations;
    if (snapshot == null) {
      if (_probing) {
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
        leafName.isEmpty
            ? localizations.networkDetectionNoProxy
            : localizations.serviceFailed,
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
    final hops = snapshot.hops;
    final children = <Widget>[
      _ChainRow(
        glyph: AppGlyphs.target,
        lineBelow: true,
        child: _entryLine(context, snapshot),
      ),
    ];
    for (var i = 1; i < hops.length; i++) {
      children.add(
        _ChainRow(
          glyph: AppGlyphs.link,
          lineBelow: true,
          child: _relayLine(
            context,
            hops[i],
            groupNameOf(groupMembers, hops[i].name),
          ),
        ),
      );
    }
    children.add(
      _ChainRow(
        glyph: AppGlyphs.language,
        lineBelow: false,
        child: _landingLine(context, snapshot, isStart),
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
      geo?.country ?? geo?.countryCode,
      geo?.city,
      geo?.org,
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
          maxLines: 1,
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
    final subline = landing == null
        ? isStart
              ? localizations.serviceFailed
              : localizations.notRunning
        : [
            geo?.country ?? geo?.countryCode,
            geo?.asn != null ? 'AS${geo?.asn}' : null,
            geo?.org,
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
            maxLines: 1,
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
    final serverValue = [
      if (server != null)
        '$server${entry.port != null ? ':${entry.port}' : ''}',
      if (ip != null && ip != server) '(${maskIp(ip, masked: _maskIp)})',
    ].join(' ');
    final location = [
      entry.geo?.country ?? entry.geo?.countryCode,
      entry.geo?.city,
      entry.geo?.org,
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
          landing?.country ?? landing?.countryCode ?? '—',
        ),
        _detailRow(
          context,
          localizations.networkDetectionCity,
          landing?.city ?? '—',
        ),
        _detailRow(
          context,
          'ASN',
          landing?.asn == null ? '—' : 'AS${landing?.asn}',
        ),
        _detailRow(context, localizations.ipOrganization, landing?.org ?? '—'),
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
