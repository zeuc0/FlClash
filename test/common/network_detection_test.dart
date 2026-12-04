import 'dart:io';

import 'package:fl_clash/common/network_detection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maskIp keeps the first two octets when masked', () {
    expect(maskIp('59.38.1.2', masked: true), '59.38.***.***');
    expect(maskIp('59.38.1.2', masked: false), '59.38.1.2');
    expect(maskIp('example.com', masked: true), 'example.com');
    expect(maskIp('2409:8057:1:2:3:4:5:6', masked: true), '2409:8057:***');
  });

  test('flagEmoji renders regional indicators', () {
    expect(flagEmoji('CN'), '\u{1F1E8}\u{1F1F3}');
    expect(flagEmoji('hk'), '\u{1F1ED}\u{1F1F0}');
    expect(flagEmoji('C'), isNull);
    expect(flagEmoji('C1'), isNull);
    expect(flagEmoji(null), isNull);
  });

  test('isGlobalUnicastIp rejects private and special space', () {
    expect(isGlobalUnicastIp('59.38.1.2'), isTrue);
    expect(isGlobalUnicastIp('8.8.8.8'), isTrue);
    expect(isGlobalUnicastIp('2409:8057::1'), isTrue);
    expect(isGlobalUnicastIp('10.0.0.1'), isFalse);
    expect(isGlobalUnicastIp('192.168.1.1'), isFalse);
    expect(isGlobalUnicastIp('172.16.0.1'), isFalse);
    expect(isGlobalUnicastIp('127.0.0.1'), isFalse);
    expect(isGlobalUnicastIp('100.64.0.1'), isFalse);
    expect(isGlobalUnicastIp('198.18.0.5'), isFalse);
    expect(isGlobalUnicastIp('198.19.0.5'), isFalse);
    expect(isGlobalUnicastIp('169.254.1.1'), isFalse);
    expect(isGlobalUnicastIp('::1'), isFalse);
    expect(isGlobalUnicastIp('fe80::1'), isFalse);
    expect(isGlobalUnicastIp('fc00::1'), isFalse);
    expect(isGlobalUnicastIp('not an ip'), isFalse);
  });

  test('parseIpApiGeo reads the success shape', () {
    final geo = parseIpApiGeo(
      '{"status":"success","query":"59.38.1.2","country":"China",'
      '"countryCode":"CN","regionName":"Guangdong","city":"Guangzhou",'
      '"isp":"CHINANET","org":"CHINANET","as":"AS4134 CHINANET-BACKBONE"}',
    );
    expect(geo?.ip, '59.38.1.2');
    expect(geo?.country, 'China');
    expect(geo?.countryCode, 'CN');
    expect(geo?.region, 'Guangdong');
    expect(geo?.city, 'Guangzhou');
    expect(geo?.asn, 4134);
    expect(geo?.org, 'CHINANET');
    expect(parseIpApiGeo('{"status":"fail","query":"1.2.3.4"}'), isNull);
    expect(parseIpApiGeo('not json'), isNull);
    expect(parseIpApiGeo('[]'), isNull);
  });

  test('parseIpSbGeo reads the geoip shape', () {
    final geo = parseIpSbGeo(
      '{"ip":"163.5.1.2","country":"Hong Kong","country_code":"HK",'
      '"region":"Hong Kong","city":"Hong Kong","isp":"Example ISP",'
      '"organization":"Private Customer","asn":24429}',
    );
    expect(geo?.ip, '163.5.1.2');
    expect(geo?.countryCode, 'HK');
    expect(geo?.asn, 24429);
    expect(geo?.org, 'Private Customer');
    expect(parseIpSbGeo('{"ip":"1.2.3.4","asn":"AS1234"}')?.asn, 1234);
    expect(parseIpSbGeo('garbage'), isNull);
  });

  test('parseCloudflareTrace reads ip and loc lines', () {
    final geo = parseCloudflareTrace(
      'fl=1\nip=163.5.1.2\nts=1\nvisit_scheme=https\nloc=HK\n',
    );
    expect(geo?.ip, '163.5.1.2');
    expect(geo?.countryCode, 'HK');
    expect(parseCloudflareTrace('loc=HK\n'), isNull);
    expect(parseCloudflareTrace(''), isNull);
  });

  test('parseProxiedGeo dispatches on the winning url', () {
    expect(
      parseProxiedGeo(
        'http://ip-api.com/json',
        '{"status":"success","query":"1.2.3.4"}',
      )?.ip,
      '1.2.3.4',
    );
    expect(
      parseProxiedGeo('https://api.ip.sb/geoip', '{"ip":"1.2.3.4"}')?.ip,
      '1.2.3.4',
    );
    expect(
      parseProxiedGeo(
        'https://www.cloudflare.com/cdn-cgi/trace',
        'ip=1.2.3.4\nloc=US\n',
      )?.ip,
      '1.2.3.4',
    );
    expect(parseProxiedGeo('https://example.com/x', '{}'), isNull);
  });

  test('landingUrls follows the chosen source', () {
    expect(landingUrls(DetectionGeoSource.ipApi), ['http://ip-api.com/json']);
    expect(landingUrls(DetectionGeoSource.ipSb), ['https://api.ip.sb/geoip']);
    expect(landingUrls(DetectionGeoSource.auto), [
      'http://ip-api.com/json',
      'https://api.ip.sb/geoip',
      'https://www.cloudflare.com/cdn-cgi/trace',
    ]);
    expect(DetectionGeoSource.byId('ip-api'), DetectionGeoSource.ipApi);
    expect(DetectionGeoSource.byId('nope'), DetectionGeoSource.auto);
    expect(DetectionGeoSource.byId(null), DetectionGeoSource.auto);
  });

  test('groupNameOf returns the first group holding the proxy', () {
    const members = {
      'nodes': ['a', 'b'],
      'relays': ['c'],
    };
    expect(groupNameOf(members, 'c'), 'relays');
    expect(groupNameOf(members, 'z'), isNull);
  });

  test('resolveChain follows dialer-proxy entry first', () async {
    final definitions = {
      'leaf': {
        'name': 'leaf',
        'type': 'trojan',
        'server': 'leaf.example.com',
        'port': 20002,
        'dialer-proxy': 'relay',
      },
      'relay': {
        'name': 'relay',
        'type': 'trojan',
        'server': 'relay.example.com',
        'port': '20003',
      },
    };
    final hops = await resolveChain((name) async => definitions[name], 'leaf');
    expect(hops.map((hop) => hop.name), ['leaf', 'relay']);
    expect(hops.first.server, 'leaf.example.com');
    expect(hops.first.port, 20002);
    expect(hops.last.port, 20003);
    expect(hops.last.type, 'trojan');
    expect(entryHopOf(hops).name, 'relay');
    expect(physicalHopOrder(hops).map((hop) => hop.name), ['relay', 'leaf']);
  });

  test('resolveChain stops at a cycle or a missing definition', () async {
    final cyclic = {
      'a': {'name': 'a', 'type': 'socks5', 'dialer-proxy': 'b'},
      'b': {'name': 'b', 'type': 'socks5', 'dialer-proxy': 'a'},
    };
    expect(
      (await resolveChain(
        (name) async => cyclic[name],
        'a',
      )).map((hop) => hop.name),
      ['a', 'b'],
    );
    final missing = {
      'a': {'name': 'a', 'type': 'socks5', 'dialer-proxy': 'gone'},
    };
    final hops = await resolveChain((name) async => missing[name], 'a');
    expect(hops.map((hop) => hop.name), ['a', 'gone']);
    expect(hops.last.type, '');
  });

  test('resolveChain caps the walk and keeps a direct proxy', () async {
    final long = {
      for (var i = 0; i < 6; i++)
        'n$i': {'name': 'n$i', 'dialer-proxy': 'n${i + 1}'},
    };
    final hops = await resolveChain(
      (name) async => long[name],
      'n0',
      maxHops: 3,
    );
    expect(hops.length, 3);
    final direct = await resolveChain(
      (name) async => {
        'only': {'name': 'only', 'type': 'http'},
      }[name],
      'only',
    );
    expect(direct.length, 1);
    final emptyDialer = await resolveChain(
      (name) async => {
        'only': {'name': 'only', 'dialer-proxy': ''},
      }[name],
      'only',
    );
    expect(emptyDialer.length, 1);
  });

  test('probeEntry resolves and times the dial, geo follows the ip', () async {
    final requested = <Uri>[];
    final dialed = <(InternetAddress, int)>[];
    final runner = NetworkDetectionRunner(
      lookup: (host) async => [InternetAddress('59.38.1.2')],
      connect: (address, port) async {
        dialed.add((address, port));
        return 18;
      },
      fetch: (url) async {
        requested.add(url);
        return '{"status":"success","query":"59.38.1.2","country":"China",'
            '"countryCode":"CN","regionName":"Guangdong",'
            '"city":"Guangzhou","isp":"CHINANET","org":"CHINANET",'
            '"as":"AS4134 CHINANET-BACKBONE"}';
      },
    );
    final entry = await runner.probeEntry(
      const DetectionHop(
        name: 'node',
        type: 'trojan',
        server: 'entry.example.com',
        port: 20002,
      ),
    );
    expect(entry.ip, '59.38.1.2');
    expect(entry.delayMs, 18);
    expect(entry.geo, isNull);
    expect(entry.unconfirmed, isTrue);
    expect(dialed.length, 1);
    expect(dialed.single.$1.address, '59.38.1.2');
    expect(dialed.single.$2, 20002);
    final geo = await runner.probeEntryGeo(entry.ip, DetectionGeoSource.auto);
    expect(geo?.city, 'Guangzhou');
    expect(geo?.asn, 4134);
    expect(requested.single.path, '/json/59.38.1.2');
  });

  test('probeEntry leaves the address unknown on Fake-IP-only dns', () async {
    final requested = <Uri>[];
    final dialed = <(InternetAddress, int)>[];
    final runner = NetworkDetectionRunner(
      lookup: (host) async => [InternetAddress('198.18.0.5')],
      connect: (address, port) async {
        dialed.add((address, port));
        throw const SocketException('no route');
      },
      fetch: (url) async {
        requested.add(url);
        return '{"status":"success","query":"59.38.9.9","country":"China",'
            '"countryCode":"CN","city":"Guangzhou"}';
      },
    );
    final entry = await runner.probeEntry(
      const DetectionHop(
        name: 'node',
        server: 'entry.example.com',
        port: 20002,
      ),
    );
    expect(entry.ip, isNull);
    expect(entry.delayMs, isNull);
    expect(entry.geo, isNull);
    expect(entry.unconfirmed, isTrue);
    expect(dialed, isEmpty);
    expect(requested, isEmpty);
    expect(
      await runner.probeEntryGeo(entry.ip, DetectionGeoSource.auto),
      isNull,
    );
  });

  test('a live dialed address wins over a fresh resolution', () async {
    final dialed = <(InternetAddress, int)>[];
    final runner = NetworkDetectionRunner(
      lookup: (host) async => [InternetAddress('59.38.1.2')],
      connect: (address, port) async {
        dialed.add((address, port));
        return 18;
      },
      fetch: (url) async => throw HttpException('down', uri: url),
    );
    final entry = await runner.probeEntry(
      const DetectionHop(
        name: 'node',
        server: 'entry.example.com',
        port: 20002,
      ),
      liveIp: '203.0.113.7',
    );
    expect(entry.ip, '203.0.113.7');
    expect(entry.delayMs, 18);
    expect(entry.unconfirmed, isFalse);
    expect(dialed.single.$1.address, '203.0.113.7');
    expect(dialed.single.$2, 20002);
  });

  test('probeEntry handles literal servers and failures', () async {
    var lookups = 0;
    final runner = NetworkDetectionRunner(
      lookup: (host) async {
        lookups++;
        return [InternetAddress('59.38.1.2')];
      },
      connect: (address, port) async => 22,
      fetch: (url) async => throw HttpException('down', uri: url),
    );
    final literal = await runner.probeEntry(
      const DetectionHop(name: 'lan', server: '192.168.1.10', port: 8080),
    );
    expect(lookups, 0);
    expect(literal.ip, '192.168.1.10');
    expect(literal.delayMs, 22);
    expect(literal.geo, isNull);
    expect(literal.unconfirmed, isTrue);
    final noServer = await runner.probeEntry(const DetectionHop(name: 'bare'));
    expect(noServer.ip, isNull);
    expect(noServer.delayMs, isNull);
    expect(noServer.geo, isNull);
    expect(noServer.unconfirmed, isTrue);
    expect(
      await runner.probeEntryGeo('59.38.1.2', DetectionGeoSource.ipSb),
      isNull,
    );
  });

  group('sameIp', () {
    test('compares parsed addresses, not spellings', () {
      expect(sameIp('1.2.3.4', '1.2.3.4'), isTrue);
      expect(sameIp('1.2.3.4', '1.2.3.5'), isFalse);
      expect(sameIp('2607:8700:0:0:0:0:0:1', '2607:8700::1'), isTrue);
      expect(sameIp('::ffff:1.2.3.4', '1.2.3.4'), isTrue);
      expect(sameIp('example.test', '1.2.3.4'), isFalse);
      expect(sameIp(null, '1.2.3.4'), isFalse);
      expect(sameIp(null, null), isFalse);
    });
  });

  group('validateLandingChains', () {
    test('the dialed leaf heads the chain', () {
      expect(validateLandingChains(['N0', 'G0'], 'N0'), isTrue);
      expect(validateLandingChains(['DIRECT'], 'N0'), isFalse);
      expect(validateLandingChains(['G0', 'N0'], 'N0'), isFalse);
      expect(validateLandingChains([], 'N0'), isFalse);
    });
  });

  group('detectionPath', () {
    test('the same address on both ends is a direct hop', () {
      expect(detectionPath('1.2.3.4', '1.2.3.4'), DetectionPath.direct);
      expect(
        detectionPath('2607:8700:0:0:0:0:0:1', '2607:8700::1'),
        DetectionPath.direct,
      );
      expect(detectionPath('::ffff:1.2.3.4', '1.2.3.4'), DetectionPath.direct);
    });

    test('one node leaving through another address is a relay', () {
      expect(
        detectionPath('27.44.127.109', '103.151.172.36'),
        DetectionPath.relay,
      );
      expect(detectionPath('1.2.3.4', '5.6.7.8'), DetectionPath.relay);
    });

    test('a missing address claims neither', () {
      expect(detectionPath(null, '1.2.3.4'), DetectionPath.unconfirmed);
      expect(detectionPath('1.2.3.4', null), DetectionPath.unconfirmed);
      expect(detectionPath(null, null), DetectionPath.unconfirmed);
    });
  });

  group('pickLiveEntryIp', () {
    LiveEntryRecord record(
      List<String> chains,
      String remoteDestination, {
      bool isActive = true,
      DateTime? start,
    }) {
      return (
        chains: chains,
        remoteDestination: remoteDestination,
        isActive: isActive,
        start: start ?? DateTime(2026, 12, 3, 21),
      );
    }

    test('prefers the newest live connection through the leaf', () {
      final records = [
        record(
          ['N0'],
          '5.6.7.8',
          isActive: false,
          start: DateTime(2026, 12, 3, 22),
        ),
        record(['N0'], '1.2.3.4', start: DateTime(2026, 12, 3, 21)),
        record(['N0'], '9.9.9.9', start: DateTime(2026, 12, 3, 20)),
      ];
      expect(pickLiveEntryIp(records, 'N0'), '1.2.3.4');
    });

    test('ignores other leaves, direct dials and private addresses', () {
      final records = [
        record(['OTHER'], '1.2.3.4'),
        record(['DIRECT'], '1.2.3.4'),
        record(['N0'], '198.18.0.9'),
        record(['N0'], 'entry.test'),
        record(['N0'], ''),
        record([], '1.2.3.4'),
      ];
      expect(pickLiveEntryIp(records, 'N0'), isNull);
    });
  });
}
