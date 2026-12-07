import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum DetectionGeoSource {
  auto('auto'),
  ipApi('ip-api'),
  ipSb('ip.sb'),
  ipWhoIs('ipwho.is'),
  freeIpApi('freeipapi');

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
    this.asName,
    this.org,
    this.isp,
    this.latitude,
    this.longitude,
    this.timezone,
    this.sourceName,
  });

  final String ip;
  final String? countryCode;
  final String? country;
  final String? region;
  final String? city;
  final int? asn;
  final String? asName;
  final String? org;
  final String? isp;
  final double? latitude;
  final double? longitude;
  final String? timezone;
  final String? sourceName;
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

String? _string(Map<String, dynamic>? json, String key) {
  final value = json?[key];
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

String? _asNameOf(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'AS\d+\s+(.*)').firstMatch(value);
  final name = match?.group(1)?.trim();
  return name == null || name.isEmpty ? null : name;
}

double? _doubleOf(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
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
      asName: _asNameOf(json['as']),
      org: _string(json, 'org'),
      isp: _string(json, 'isp'),
      latitude: _doubleOf(json['lat']),
      longitude: _doubleOf(json['lon']),
      timezone: _string(json, 'timezone'),
      sourceName: 'ip-api.com',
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
      asName:
          _string(json, 'asn_organization') ??
          _string(json, 'asname') ??
          _asNameOf(json['asn']) ??
          _asNameOf(json['as']),
      org: _string(json, 'organization'),
      isp: _string(json, 'isp'),
      latitude: _doubleOf(json['latitude']),
      longitude: _doubleOf(json['longitude']),
      timezone: _string(json, 'timezone'),
      sourceName: 'ip.sb',
    );
  } catch (_) {
    return null;
  }
}

DetectionGeo? parseIpWhoIsGeo(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;
    if (json['success'] != true) return null;
    final ip = _string(json, 'ip');
    if (ip == null) return null;
    final connection = json['connection'];
    final connectionMap = connection is Map<String, dynamic>
        ? connection
        : null;
    final timezone = json['timezone'];
    final timezoneMap = timezone is Map<String, dynamic> ? timezone : null;
    return DetectionGeo(
      ip: ip,
      countryCode: _string(json, 'country_code'),
      country: _string(json, 'country'),
      region: _string(json, 'region'),
      city: _string(json, 'city'),
      asn: _asnOf(connectionMap?['asn']),
      asName: _string(connectionMap, 'org'),
      org: _string(connectionMap, 'org'),
      isp: _string(connectionMap, 'isp'),
      latitude: _doubleOf(json['latitude']),
      longitude: _doubleOf(json['longitude']),
      timezone: _string(timezoneMap, 'id'),
      sourceName: 'ipwho.is',
    );
  } catch (_) {
    return null;
  }
}

DetectionGeo? parseFreeIpApiGeo(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;
    final ip = _string(json, 'ipAddress');
    if (ip == null) return null;
    final org = _string(json, 'asnOrganization');
    return DetectionGeo(
      ip: ip,
      countryCode: _string(json, 'countryCode'),
      country: _string(json, 'countryName'),
      region: _string(json, 'regionName'),
      city: _string(json, 'cityName'),
      asn: _asnOf(json['asn']),
      asName: org,
      org: org,
      isp: org,
      latitude: _doubleOf(json['latitude']),
      longitude: _doubleOf(json['longitude']),
      sourceName: 'freeipapi.com',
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
    sourceName: 'cloudflare.com',
  );
}

DetectionGeo? parseProxiedGeo(String url, String body) {
  if (url.contains('ip-api.com')) return parseIpApiGeo(body);
  if (url.contains('api.ip.sb')) return parseIpSbGeo(body);
  if (url.contains('ipwho.is')) return parseIpWhoIsGeo(body);
  if (url.contains('freeipapi.com')) return parseFreeIpApiGeo(body);
  if (url.contains('cloudflare.com')) return parseCloudflareTrace(body);
  return null;
}

// The free ip-api.com endpoint serves HTTP only; HTTPS needs a paid plan.
String ipApiQueryUrl([String? host]) =>
    host == null ? 'http://ip-api.com/json' : 'http://ip-api.com/json/$host';

String ipSbQueryUrl([String? host]) =>
    host == null ? 'https://api.ip.sb/geoip' : 'https://api.ip.sb/geoip/$host';

String ipWhoIsQueryUrl([String? host]) =>
    host == null ? 'https://ipwho.is' : 'https://ipwho.is/$host';

String freeIpApiQueryUrl([String? host]) => host == null
    ? 'https://free.freeipapi.com/api/v1/json'
    : 'https://free.freeipapi.com/api/v1/json/$host';

const cloudflareTraceUrl = 'https://www.cloudflare.com/cdn-cgi/trace';

// Providers tried in order for a specific address. The trace endpoint
// answers only for the caller, so it stays landing-only.
const _autoChain = [
  DetectionGeoSource.ipApi,
  DetectionGeoSource.ipSb,
  DetectionGeoSource.ipWhoIs,
  DetectionGeoSource.freeIpApi,
];

List<DetectionGeoSource> _chainOf(DetectionGeoSource source) =>
    source == DetectionGeoSource.auto ? _autoChain : [source];

String _geoQueryUrl(DetectionGeoSource source, [String? host]) =>
    switch (source) {
      DetectionGeoSource.ipApi => ipApiQueryUrl(host),
      DetectionGeoSource.ipSb => ipSbQueryUrl(host),
      DetectionGeoSource.ipWhoIs => ipWhoIsQueryUrl(host),
      DetectionGeoSource.freeIpApi => freeIpApiQueryUrl(host),
      DetectionGeoSource.auto => ipApiQueryUrl(host),
    };

DetectionGeo? Function(String) _geoParser(DetectionGeoSource source) =>
    switch (source) {
      DetectionGeoSource.ipApi || DetectionGeoSource.auto => parseIpApiGeo,
      DetectionGeoSource.ipSb => parseIpSbGeo,
      DetectionGeoSource.ipWhoIs => parseIpWhoIsGeo,
      DetectionGeoSource.freeIpApi => parseFreeIpApiGeo,
    };

List<String> landingUrls(DetectionGeoSource source) {
  final urls = _chainOf(source).map(_geoQueryUrl).toList();
  if (source == DetectionGeoSource.auto) urls.add(cloudflareTraceUrl);
  return urls;
}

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

bool _isRoutedHead(String head) =>
    head != 'DIRECT' && head != 'REJECT' && head != 'REJECT-DROP';

/// The node actually carrying proxied traffic: the dialed leaf of the
/// newest usable connection. Records started before [since] belong to an
/// older route and never win; without one, the answer is null and the
/// caller falls back to the selected node.
String? pickEffectiveLeaf(
  Iterable<LiveEntryRecord> records, {
  DateTime? since,
}) {
  LiveEntryRecord? best;
  for (final record in records) {
    if (record.chains.isEmpty || !_isRoutedHead(record.chains.first)) {
      continue;
    }
    if (since != null && record.start.isBefore(since)) continue;
    if (best == null ||
        (record.isActive && !best.isActive) ||
        (record.isActive == best.isActive &&
            record.start.isAfter(best.start))) {
      best = record;
    }
  }
  return best?.chains.first;
}

/// The carrier behind an entry or landing address, in Chinese. Names match
/// most specific first and an ASN decides only when no name matches; an
/// unknown carrier yields null so the raw string stays on screen.
String? chineseCarrierName(DetectionGeo geo) {
  final lowered = [
    geo.isp,
    geo.org,
    geo.asName,
  ].whereType<String>().map((value) => value.toLowerCase()).toList();
  bool has(List<String> needles) =>
      lowered.any((candidate) => needles.any(candidate.contains));
  if (has(['chinanet', 'china telecom', 'cn2', 'china169', '电信'])) {
    return '中国电信';
  }
  if (has(['china unicom', 'unicom', 'cncn', '联通'])) return '中国联通';
  if (has(['china mobile', 'cmcc', 'cmnet', '移动'])) return '中国移动';
  if (has(['broadcasting', 'cbn', '广电'])) return '中国广电';
  if (has(['peng', 'great wall', '长城', '鹏博士'])) return '鹏博士';
  if (has(['cernet', 'education', '教育'])) return '中国教育网';
  if (has(['cstnet', 'science and technology', '科技'])) return '中国科技网';
  if (has(['alibaba', 'aliyun', '阿里'])) return '阿里云';
  if (has(['tencent', '腾讯'])) return '腾讯云';
  if (has(['huawei', '华为'])) return '华为云';
  if (has(['baidu', '百度'])) return '百度云';
  if (has(['jd.com', 'jd cloud', 'jingdong', '京东'])) return '京东云';
  if (has(['ucloud'])) return 'UCloud';
  if (has(['bgp'])) return 'BGP 多线';
  switch (geo.asn) {
    case 4134 || 4837:
      return '中国电信';
    case 9929:
      return '中国联通';
    case 9808 || 58453:
      return '中国移动';
    case 4538:
      return '中国教育网';
    case 7497:
      return '中国科技网';
  }
  return null;
}

const _chineseCities = <String, String>{
  'guangzhou': '广州',
  'shenzhen': '深圳',
  'shanghai': '上海',
  'beijing': '北京',
  'hong kong': '香港',
  'hongkong': '香港',
  'bengbu': '蚌埠',
  'pengpu': '蚌埠',
  'chengdu': '成都',
  'chongqing': '重庆',
  'hangzhou': '杭州',
  'nanjing': '南京',
  'wuhan': '武汉',
  "xi'an": '西安',
  'xian': '西安',
  'tianjin': '天津',
  'suzhou': '苏州',
  'changsha': '长沙',
  'zhengzhou': '郑州',
  'qingdao': '青岛',
  'dalian': '大连',
  'ningbo': '宁波',
  'xiamen': '厦门',
  'fuzhou': '福州',
  'hefei': '合肥',
  'kunming': '昆明',
  'guiyang': '贵阳',
  'nanning': '南宁',
  'haikou': '海口',
  'lanzhou': '兰州',
  'xining': '西宁',
  'yinchuan': '银川',
  'hohhot': '呼和浩特',
  'urumqi': '乌鲁木齐',
  'lhasa': '拉萨',
  'taipei': '台北',
  'macao': '澳门',
  'macau': '澳门',
  'shantou': '汕头',
  'jieyang': '揭阳',
  'chaozhou': '潮州',
  'dongguan': '东莞',
  'foshan': '佛山',
  'zhuhai': '珠海',
  'huizhou': '惠州',
  'zhongshan': '中山',
  'jiangmen': '江门',
  'zhanjiang': '湛江',
  'maoming': '茂名',
  'yangjiang': '阳江',
  'shaoguan': '韶关',
  'meizhou': '梅州',
  'heyuan': '河源',
  'qingyuan': '清远',
  'zhaoqing': '肇庆',
  'yunfu': '云浮',
  'shanwei': '汕尾',
  'tokyo': '东京',
  'osaka': '大阪',
  'singapore': '新加坡',
  'los angeles': '洛杉矶',
  'new york': '纽约',
  'san francisco': '旧金山',
  'london': '伦敦',
  'frankfurt': '法兰克福',
  'seoul': '首尔',
  'sydney': '悉尼',
  'toronto': '多伦多',
};

String? chineseCityName(String? city) {
  if (city == null) return null;
  return _chineseCities[city.toLowerCase().trim()];
}

const _chineseCountries = <String, String>{
  'CN': '中国',
  'HK': '香港',
  'MO': '澳门',
  'TW': '台湾',
  'JP': '日本',
  'US': '美国',
  'SG': '新加坡',
  'KR': '韩国',
  'GB': '英国',
  'DE': '德国',
  'FR': '法国',
  'AU': '澳大利亚',
  'CA': '加拿大',
  'NL': '荷兰',
  'RU': '俄罗斯',
  'IN': '印度',
  'BR': '巴西',
  'ID': '印度尼西亚',
  'MY': '马来西亚',
  'TH': '泰国',
  'VN': '越南',
  'PH': '菲律宾',
  'TR': '土耳其',
  'AE': '阿联酋',
  'ZA': '南非',
};

String? chineseCountryName(String? country, String? countryCode) {
  final byCode = countryCode == null
      ? null
      : _chineseCountries[countryCode.toUpperCase()];
  if (byCode != null) return byCode;
  if (country == null) return null;
  const byName = <String, String>{
    'china': '中国',
    'hong kong': '香港',
    'japan': '日本',
    'united states': '美国',
    'singapore': '新加坡',
    'south korea': '韩国',
    'taiwan': '台湾',
  };
  return byName[country.toLowerCase().trim()];
}

/// The place part of a collapsed geo line: city, else country, in Chinese
/// where known, else the raw string.
String? geoPlaceLabel(DetectionGeo geo) =>
    chineseCityName(geo.city) ??
    geo.city ??
    chineseCountryName(geo.country, geo.countryCode) ??
    geo.country ??
    geo.countryCode;

/// The carrier part of a collapsed geo line: the mapped Chinese name, else
/// the raw organization or ISP string.
String? geoCarrierLabel(DetectionGeo geo) =>
    chineseCarrierName(geo) ?? geo.org ?? geo.isp;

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
    for (final attempt in _chainOf(source)) {
      final geo = await _fetchGeo(
        _geoQueryUrl(attempt, ip),
        _geoParser(attempt),
      );
      if (geo != null) return geo;
    }
    return null;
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
