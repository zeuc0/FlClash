import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum DetectionGeoSource {
  auto('auto'),
  ipApi('ip-api'),
  ipSb('ip.sb');

  const DetectionGeoSource(this.id);

  final String id;

  static DetectionGeoSource byId(String? id) {
    for (final source in values) {
      if (source.id == id) return source;
    }
    return DetectionGeoSource.auto;
  }
}

class DetectionGeo {
  const DetectionGeo({
    required this.ip,
    this.countryCode,
    this.country,
    this.region,
    this.city,
    this.asn,
    this.org,
  });

  final String ip;
  final String? countryCode;
  final String? country;
  final String? region;
  final String? city;
  final int? asn;
  final String? org;
}

class DetectionHop {
  const DetectionHop({
    required this.name,
    this.type = '',
    this.server,
    this.port,
  });

  final String name;
  final String type;
  final String? server;
  final int? port;
}

class DetectionEntry {
  const DetectionEntry({
    required this.name,
    this.type = '',
    this.server,
    this.port,
    this.ip,
    this.delayMs,
    this.geo,
    this.unconfirmed = false,
  });

  final String name;
  final String type;
  final String? server;
  final int? port;
  final String? ip;
  final int? delayMs;
  final DetectionGeo? geo;
  final bool unconfirmed;
}

String? _string(Map<String, dynamic> json, String key) {
  final value = json[key];
  return value is String && value.isNotEmpty ? value : null;
}

int? _asnOf(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) {
    final match = RegExp(r'AS(\d+)').firstMatch(value);
    if (match != null) return int.tryParse(match.group(1)!);
    return int.tryParse(value);
  }
  return null;
}

DetectionGeo? parseIpApiGeo(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;
    if (json['status'] != 'success') return null;
    final ip = _string(json, 'query');
    if (ip == null) return null;
    return DetectionGeo(
      ip: ip,
      countryCode: _string(json, 'countryCode'),
      country: _string(json, 'country'),
      region: _string(json, 'regionName'),
      city: _string(json, 'city'),
      asn: _asnOf(json['as']),
      org: _string(json, 'org') ?? _string(json, 'isp'),
    );
  } catch (_) {
    return null;
  }
}

DetectionGeo? parseIpSbGeo(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;
    final ip = _string(json, 'ip');
    if (ip == null) return null;
    return DetectionGeo(
      ip: ip,
      countryCode: _string(json, 'country_code'),
      country: _string(json, 'country'),
      region: _string(json, 'region'),
      city: _string(json, 'city'),
      asn: _asnOf(json['asn']),
      org: _string(json, 'organization') ?? _string(json, 'isp'),
    );
  } catch (_) {
    return null;
  }
}

DetectionGeo? parseCloudflareTrace(String body) {
  String? ip;
  String? loc;
  for (final line in body.split('\n')) {
    final parts = line.split('=');
    if (parts.length != 2) continue;
    switch (parts[0].trim()) {
      case 'ip':
        ip = parts[1].trim();
      case 'loc':
        loc = parts[1].trim();
    }
  }
  if (ip == null || ip.isEmpty) return null;
  return DetectionGeo(
    ip: ip,
    countryCode: loc != null && loc.isNotEmpty ? loc : null,
  );
}

DetectionGeo? parseProxiedGeo(String url, String body) {
  if (url.contains('ip-api.com')) return parseIpApiGeo(body);
  if (url.contains('api.ip.sb')) return parseIpSbGeo(body);
  if (url.contains('cloudflare.com')) return parseCloudflareTrace(body);
  return null;
}

// The free ip-api.com endpoint serves HTTP only; HTTPS needs a paid plan.
String ipApiQueryUrl([String? host]) =>
    host == null ? 'http://ip-api.com/json' : 'http://ip-api.com/json/$host';

String ipSbQueryUrl([String? host]) =>
    host == null ? 'https://api.ip.sb/geoip' : 'https://api.ip.sb/geoip/$host';

const cloudflareTraceUrl = 'https://www.cloudflare.com/cdn-cgi/trace';

List<String> landingUrls(DetectionGeoSource source) => switch (source) {
  DetectionGeoSource.ipApi => [ipApiQueryUrl()],
  DetectionGeoSource.ipSb => [ipSbQueryUrl()],
  DetectionGeoSource.auto => [
    ipApiQueryUrl(),
    ipSbQueryUrl(),
    cloudflareTraceUrl,
  ],
};

String? groupNameOf(Map<String, List<String>> groupMembers, String proxyName) {
  for (final entry in groupMembers.entries) {
    if (entry.value.contains(proxyName)) return entry.key;
  }
  return null;
}

String maskIp(String ip, {required bool masked}) {
  if (!masked) return ip;
  final v4 = ip.split('.');
  if (v4.length == 4 && v4.every((part) => int.tryParse(part) != null)) {
    return '${v4[0]}.${v4[1]}.***.***';
  }
  final v6 = ip.split(':').where((part) => part.isNotEmpty).toList();
  if (ip.contains(':') && v6.length >= 2) {
    return '${v6[0]}:${v6[1]}:***';
  }
  return ip;
}

String? flagEmoji(String? countryCode) {
  if (countryCode == null) return null;
  final code = countryCode.toUpperCase();
  if (code.length != 2) return null;
  final units = code.codeUnits;
  if (units.any((unit) => unit < 0x41 || unit > 0x5A)) return null;
  return String.fromCharCodes(units.map((unit) => 0x1F1E6 + unit - 0x41));
}

bool isGlobalUnicastIp(String ip) {
  final address = InternetAddress.tryParse(ip);
  if (address == null) return false;
  final bytes = address.rawAddress;
  if (bytes.length == 4) return _isGlobalUnicastV4(bytes);
  return _isGlobalUnicastV6(bytes);
}

bool _isGlobalUnicastV4(List<int> b) {
  final b0 = b[0];
  final b1 = b[1];
  if (b0 == 0 || b0 == 10 || b0 == 127) return false;
  if (b0 == 100 && b1 >= 64 && b1 <= 127) return false;
  if (b0 == 169 && b1 == 254) return false;
  if (b0 == 172 && b1 >= 16 && b1 <= 31) return false;
  if (b0 == 192 && b1 == 168) return false;
  if (b0 == 198 && (b1 == 18 || b1 == 19)) return false;
  if (b0 >= 224) return false;
  return true;
}

bool _isGlobalUnicastV6(List<int> b) {
  if (b.every((byte) => byte == 0)) return false;
  if (b[15] == 1 && b.sublist(0, 15).every((byte) => byte == 0)) return false;
  if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) return false;
  if ((b[0] & 0xFE) == 0xFC) return false;
  if (b[0] == 0xFF) return false;
  return true;
}

String? _dialerProxyOf(Map<String, dynamic> definition) {
  final value = definition['dialer-proxy'];
  return value is String && value.isNotEmpty ? value : null;
}

int? _portOf(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

DetectionHop _hopOf(Map<String, dynamic> definition, String fallbackName) {
  final name = definition['name'];
  final type = definition['type'];
  final server = definition['server'];
  return DetectionHop(
    name: name is String && name.isNotEmpty ? name : fallbackName,
    type: type is String ? type : '',
    server: server is String && server.isNotEmpty ? server : null,
    port: _portOf(definition['port']),
  );
}

// Definition order: leaf first, then each dialer-proxy; traffic crosses in reverse.
Future<List<DetectionHop>> resolveChain(
  Future<Map<String, dynamic>?> Function(String name) fetchDefinition,
  String leafName, {
  int maxHops = 8,
}) async {
  final hops = <DetectionHop>[];
  final seen = <String>{};
  var current = leafName;
  while (hops.length < maxHops) {
    if (!seen.add(current)) break;
    final definition = await fetchDefinition(current);
    if (definition == null) {
      hops.add(DetectionHop(name: current));
      break;
    }
    final next = _dialerProxyOf(definition);
    hops.add(_hopOf(definition, current));
    if (next == null || next.isEmpty || seen.contains(next)) break;
    current = next;
  }
  if (hops.isEmpty) hops.add(DetectionHop(name: leafName));
  return hops;
}

DetectionHop entryHopOf(List<DetectionHop> hops) => hops.last;

List<DetectionHop> physicalHopOrder(List<DetectionHop> hops) =>
    hops.reversed.toList();

String? _canonicalIp(String value) {
  final address = InternetAddress.tryParse(value);
  if (address == null) return null;
  var bytes = address.rawAddress;
  if (bytes.length == 16 &&
      bytes.sublist(0, 10).every((byte) => byte == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff) {
    bytes = bytes.sublist(12);
  }
  if (bytes.length == 4) return bytes.join('.');
  final groups = [
    for (var i = 0; i < 16; i += 2) (bytes[i] << 8) | bytes[i + 1],
  ];
  return groups.map((group) => group.toRadixString(16)).join(':');
}

bool sameIp(String? a, String? b) {
  if (a == null || b == null) return false;
  final first = _canonicalIp(a);
  return first != null && first == _canonicalIp(b);
}

bool validateLandingChains(List<String> chains, String leaf) =>
    chains.isNotEmpty && chains.first == leaf;

/// Directness is measured from the dialed entry and the observed landing, never from the config.
enum DetectionPath { direct, relay, unconfirmed }

DetectionPath detectionPath(String? entryIp, String? landingIp) {
  if (entryIp == null || landingIp == null) {
    return DetectionPath.unconfirmed;
  }
  return sameIp(entryIp, landingIp)
      ? DetectionPath.direct
      : DetectionPath.relay;
}

typedef LiveEntryRecord = ({
  List<String> chains,
  String remoteDestination,
  bool isActive,
  DateTime start,
});

String? _publicIp(String value) {
  final address = InternetAddress.tryParse(value);
  if (address == null) return null;
  return isGlobalUnicastIp(address.address) ? address.address : null;
}

String? pickLiveEntryIp(Iterable<LiveEntryRecord> records, String leaf) {
  LiveEntryRecord? best;
  String? bestIp;
  for (final record in records) {
    if (record.chains.isEmpty || record.chains.first != leaf) continue;
    final ip = _publicIp(record.remoteDestination);
    if (ip == null) continue;
    if (best == null ||
        (record.isActive && !best.isActive) ||
        (record.isActive == best.isActive &&
            record.start.isAfter(best.start))) {
      best = record;
      bestIp = ip;
    }
  }
  return bestIp;
}

typedef DetectionFetch = Future<String> Function(Uri url);
typedef DetectionLookup = Future<List<InternetAddress>> Function(String host);
typedef DetectionConnect =
    Future<int> Function(InternetAddress address, int port);

class NetworkDetectionRunner {
  NetworkDetectionRunner({
    DetectionFetch? fetch,
    DetectionLookup? lookup,
    DetectionConnect? connect,
  }) : _fetch = fetch ?? _directFetch,
       _lookup = lookup ?? _systemLookup,
       _connect = connect ?? _tcpConnect;

  static const _dnsTimeout = Duration(seconds: 5);
  static const _tcpTimeout = Duration(seconds: 3);
  static const _fetchTimeout = Duration(seconds: 8);

  final DetectionFetch _fetch;
  final DetectionLookup _lookup;
  final DetectionConnect _connect;

  static Future<List<InternetAddress>> _systemLookup(String host) {
    return InternetAddress.lookup(host).timeout(_dnsTimeout);
  }

  static Future<int> _tcpConnect(InternetAddress address, int port) async {
    final stopwatch = Stopwatch()..start();
    final socket = await Socket.connect(address, port, timeout: _tcpTimeout);
    final elapsed = stopwatch.elapsedMilliseconds;
    socket.destroy();
    return elapsed;
  }

  static Future<String> _directFetch(Uri url) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.getUrl(url).timeout(_fetchTimeout);
      final response = await request.close().timeout(_fetchTimeout);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}', uri: url);
      }
      return await response
          .transform(utf8.decoder)
          .join()
          .timeout(_fetchTimeout);
    } finally {
      client.close();
    }
  }

  Future<DetectionEntry> probeEntry(DetectionHop hop, {String? liveIp}) async {
    final server = hop.server;
    final liveAddress = liveIp == null
        ? null
        : InternetAddress.tryParse(liveIp);
    final target = liveAddress ?? await _resolveEntryAddress(server);
    final delayMs = await _probeDelay(target, hop.port);
    return DetectionEntry(
      name: hop.name,
      type: hop.type,
      server: server,
      port: hop.port,
      ip: liveAddress?.address ?? target?.address,
      delayMs: delayMs,
      unconfirmed: liveIp == null,
    );
  }

  Future<DetectionGeo?> probeEntryGeo(
    String? ip,
    DetectionGeoSource source,
  ) async {
    if (ip == null) return null;
    if (source != DetectionGeoSource.ipSb) {
      final fromIpApi = await _fetchGeo(ipApiQueryUrl(ip), parseIpApiGeo);
      if (fromIpApi != null) return fromIpApi;
      if (source == DetectionGeoSource.ipApi) return null;
    }
    return _fetchGeo(ipSbQueryUrl(ip), parseIpSbGeo);
  }

  // A literal address is the configured server itself; a resolved name that
  // lands in private or Fake-IP space is the local resolver answering, not
  // the entry, so it counts as unresolved.
  Future<InternetAddress?> _resolveEntryAddress(String? server) async {
    if (server == null) return null;
    final literal = InternetAddress.tryParse(server);
    if (literal != null) return literal;
    try {
      final addresses = await _lookup(server);
      for (final address in addresses) {
        if (isGlobalUnicastIp(address.address)) return address;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<int?> _probeDelay(InternetAddress? address, int? port) async {
    if (address == null || port == null) return null;
    try {
      return await _connect(address, port);
    } catch (_) {
      return null;
    }
  }

  Future<DetectionGeo?> _fetchGeo(
    String url,
    DetectionGeo? Function(String body) parse,
  ) async {
    try {
      return parse(await _fetch(Uri.parse(url)));
    } catch (_) {
      return null;
    }
  }
}
