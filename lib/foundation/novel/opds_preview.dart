import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:venera/foundation/novel/catalog.dart';

const maxOpdsBytes = 2 * 1024 * 1024;
const _maxPublications = 200;
const _timeout = Duration(seconds: 15);

class OpdsPublication {
  const OpdsPublication(this.title, this.authors);
  final String title;
  final List<String> authors;
}

class OpdsPreview {
  const OpdsPreview(this.publications, this.truncated);
  final List<OpdsPublication> publications;
  final bool truncated;
}

String? _text(dynamic value) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty && trimmed.length <= 500 &&
        !trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) return trimmed;
  } else if (value is Map<String, dynamic>) {
    // Multilingual strings are permitted by the Readium metadata model.
    for (final item in value.values) {
      if (item is String) {
        final text = _text(item);
        if (text != null) return text;
      }
    }
  }
  return null;
}

List<String> _authors(dynamic value) {
  final list = value is List ? value : [value];
  final authors = <String>[];
  for (final item in list.take(20)) {
    final name = _text(item is Map<String, dynamic> ? item['name'] : item);
    if (name != null) authors.add(name);
  }
  return List.unmodifiable(authors);
}

/// Metadata only; ignores every URL, acquisition, navigation, image, HTML
/// and executable field. No links are followed and no contents downloaded.
OpdsPreview decodeOpdsPreview(List<int> bytes) {
  if (bytes.length > maxOpdsBytes) {
    throw const FormatException('OPDS preview exceeds 2 MiB');
  }
  final json = jsonDecode(utf8.decode(bytes));
  if (json is! Map<String, dynamic> || json['metadata'] is! Map) {
    throw const FormatException('Expected an OPDS 2 catalog');
  }
  final books = <OpdsPublication>[];
  var truncated = false;
  var examined = 0;
  void readPublications(dynamic entries) {
    if (entries == null) return;
    if (entries is! List) {
      throw const FormatException('Invalid OPDS publications collection');
    }
    for (final publication in entries) {
      if (++examined > _maxPublications) {
        truncated = true;
        break;
      }
      if (publication is! Map<String, dynamic> ||
          publication['metadata'] is! Map<String, dynamic>) {
        throw const FormatException('Invalid publication metadata');
      }
      final metadata = publication['metadata'] as Map<String, dynamic>;
      final title = _text(metadata['title']);
      if (title == null) throw const FormatException('Invalid publication title');
      books.add(OpdsPublication(title, _authors(metadata['author'])));
    }
  }

  readPublications(json['publications']);
  final groups = json['groups'];
  if (groups != null) {
    if (groups is! List) throw const FormatException('Invalid OPDS groups');
    for (final group in groups.take(50)) {
      if (examined > _maxPublications) break;
      if (group is! Map<String, dynamic>) {
        throw const FormatException('Invalid OPDS group');
      }
      readPublications(group['publications']);
    }
    if (groups.length > 50) truncated = true;
  }
  return OpdsPreview(List.unmodifiable(books), truncated);
}

/// Restrict the preview to public IPv4 unicast addresses. No IPv6, multicast,
/// loopback, private, shared, link-local, documentation, benchmarking or
/// reserved blocks. DNS aliases resolving to prohibited addresses fail closed.
bool isPublicPreviewAddress(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  final a = b[0], c = b[1], d = b[2];
  if (a == 0 || a == 10 || a == 127 || a >= 224 ||
      (a == 100 && c >= 64 && c <= 127) ||
      (a == 169 && c == 254) ||
      (a == 172 && c >= 16 && c <= 31) ||
      (a == 192 && (c == 168 || (c == 0 && (d == 0 || d == 2)) ||
        (c == 88 && d == 99))) ||
      (a == 198 && (c == 18 || c == 19 || (c == 51 && d == 100))) ||
      (a == 203 && c == 0 && d == 113)) return false;
  return true;
}

typedef OpdsFetch = Future<List<int>> Function(Uri url);

/// Fetch exactly one reviewed catalog page after the caller obtains explicit
/// user consent. Never called from catalog import/load, app startup or CI.
Future<OpdsPreview> previewOpds(NovelSourceDescriptor source, {
  required bool consent,
  OpdsFetch? fetch,
  DateTime? today,
}) async {
  if (!consent) throw const FormatException('Explicit preview consent required');
  final checked = decodeNovelCatalog(
    utf8.encode(jsonEncode({'schemaVersion': 1, 'sources': [source.toJson()]})),
    today: today,
  ).single;
  if (checked.status != 'active' || checked.format != 'opds2') {
    throw const FormatException('Only reviewed active OPDS 2 sources can be previewed');
  }
  return decodeOpdsPreview(await (fetch ?? _fetchOnePage)(checked.catalogUrl));
}

Future<List<int>> _fetchOnePage(Uri url) async {
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..idleTimeout = _timeout
    ..autoUncompress = false
    ..findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, proxyHost, proxyPort) async {
    if (proxyHost != null || proxyPort != null || uri.origin != url.origin) {
      throw const SocketException('Unexpected catalog connection target');
    }
    final addresses = await InternetAddress.lookup(
      url.host, type: InternetAddressType.IPv4,
    ).timeout(_timeout);
    if (addresses.isEmpty || addresses.any((a) => !isPublicPreviewAddress(a))) {
      throw const SocketException('Catalog must resolve to public IPv4 addresses');
    }
    // Connect the checked address, not the hostname a second time. HttpClient
    // still validates TLS against the original HTTPS URI; never override it.
    return Socket.startConnect(addresses.first, 443);
  };

  Future<List<int>> read() async {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/opds+json');
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.headers.set(HttpHeaders.userAgentHeader, 'Venera OPDS metadata preview');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.mimeType != 'application/opds+json' ||
        (response.headers.value(HttpHeaders.contentEncodingHeader) ?? 'identity') != 'identity') {
      throw const FormatException('Expected an uncompressed OPDS 2 catalog (no redirects)');
    }
    if (response.contentLength > maxOpdsBytes) {
      throw const FormatException('OPDS preview exceeds 2 MiB');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxOpdsBytes) {
        throw const FormatException('OPDS preview exceeds 2 MiB');
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  try {
    return await read().timeout(_timeout);
  } finally {
    client.close(force: true);
  }
}
