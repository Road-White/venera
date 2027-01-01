import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/book_metadata.dart';
import 'package:venera/foundation/novel/store.dart';

const maxOpdsBytes = 2 * 1024 * 1024;
const _maxPublications = 200;
const _timeout = Duration(seconds: 15);
const _githubRawHost = 'raw.githubusercontent.com';
final _githubRawDnsUrl =
    Uri.parse('https://1.1.1.1/dns-query?name=$_githubRawHost&type=A');

class OpdsPublication {
  const OpdsPublication(this.title, this.authors, {this.openTextUrl,
    this.metadata = const NovelBookMetadata()});
  final NovelBookMetadata metadata;
  final String title;
  final List<String> authors;
  final Uri? openTextUrl;
}

class OpdsPreview {
  const OpdsPreview(this.publications, this.truncated, {this.searchEndpoint});
  final List<OpdsPublication> publications;
  final bool truncated;
  // A checked template endpoint without any query. Never fetched automatically.
  final Uri? searchEndpoint;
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

/// Only same-origin, credential-free HTTPS text acquisition URLs are eligible.
Uri? sameOriginTextUrl(Uri base, String href) {
  if (href.isEmpty || href.length > 2048 || href.contains(RegExp(r'[\s\\\x00-\x1f\x7f]'))) {
    return null;
  }
  try {
    final url = base.resolve(href);
    if (url.scheme != 'https' || !url.hasAuthority || url.host.isEmpty ||
        url.origin != base.origin ||
        url.port != 443 || url.authority.contains('@') || url.userInfo.isNotEmpty ||
        url.hasQuery || url.hasFragment) return null;
    return url;
  } on FormatException {
    return null;
  }
}

Uri? _openTextLink(dynamic links, Uri? origin) {
  if (links is! List || origin == null) return null;
  const open = {'download', 'http://opds-spec.org/acquisition/open-access'};
  const blocked = {'borrow', 'buy', 'subscribe', 'sample',
    'http://opds-spec.org/acquisition/borrow', 'http://opds-spec.org/acquisition/buy',
    'http://opds-spec.org/acquisition/subscribe', 'http://opds-spec.org/acquisition/sample'};
  for (final link in links.take(50)) {
    if (link is! Map<String, dynamic> || link['type'] != 'text/plain' ||
        link['href'] is! String || link['templated'] == true ||
        link.containsKey('properties')) continue;
    final rel = link['rel'];
    final relations = rel is List ? rel : [rel];
    if (!relations.any(open.contains) || relations.any(blocked.contains)) continue;
    final url = sameOriginTextUrl(origin, link['href'] as String);
    if (url != null) return url;
  }
  return null;
}

/// Support only the common OPDS 2 RFC 6570 query template {?query}.
/// Prefer no search over guessing at a different template or authority.
Uri? _opdsSearchEndpoint(dynamic links, Uri? origin) {
  if (links is! List || origin == null) return null;
  Uri? result;
  for (final link in links.take(50)) {
    if (link is! Map<String, dynamic> || link['type'] != 'application/opds+json' ||
        link['templated'] != true || link['href'] is! String ||
        link.containsKey('properties')) continue;
    final rel = link['rel'];
    if (!(rel == 'search' || rel is List && rel.contains('search'))) continue;
    final href = link['href'] as String;
    const suffix = '{?query}';
    if (!href.endsWith(suffix)) continue;
    final path = href.substring(0, href.length - suffix.length);
    if (path.isEmpty || path.contains('{') || path.contains('}') ||
        path.startsWith('//')) continue;
    final endpoint = sameOriginTextUrl(origin, path);
    if (endpoint == null) continue;
    try {
      validateNovelUrl(endpoint.toString());
    } on FormatException {
      continue;
    }
    if (result != null && endpoint != result) return null;
    result = endpoint;
  }
  return result;
}

/// Metadata preview; no links are followed automatically. Only an explicitly
/// open-access, same-origin TXT acquisition is retained as a user action.
OpdsPreview decodeOpdsPreview(List<int> bytes, {Uri? origin}) {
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
      books.add(OpdsPublication(title, _authors(metadata['author']),
        openTextUrl: _openTextLink(publication['links'], origin),
        metadata: NovelBookMetadata.decode({
          'description': _text(metadata['description']),
          'tags': metadata['subject'] is List
              ? (metadata['subject'] as List).take(20).map((item) =>
                  _text(item is Map ? item['name'] : item)).toList() : [],
        }, origin ?? Uri.parse('https://example.org/'))));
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
  return OpdsPreview(List.unmodifiable(books), truncated,
      searchEndpoint: _opdsSearchEndpoint(json['links'], origin));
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
  final checked = _reviewedSource(source, today);
  final loader = fetch ?? ((Uri url) => fetchNovelResource(url, 'application/opds+json', maxOpdsBytes));
  final bytes = await loader(checked.catalogUrl);
  return decodeOpdsPreview(bytes, origin: checked.catalogUrl);
}

/// Search exactly one catalog page with the user's explicitly submitted terms.
/// The only query-bearing URL is constructed here, never taken from a feed or
/// source configuration. No suggestions, automatic pagination or redirects.
Future<OpdsPreview> searchOpds(NovelSourceDescriptor source, OpdsPreview preview,
    String terms, {required bool consent, OpdsFetch? fetch, DateTime? today}) async {
  if (!consent) throw const FormatException('Explicit search consent required');
  final checked = _reviewedSource(source, today);
  final endpoint = preview.searchEndpoint;
  if (endpoint == null ||
      sameOriginTextUrl(checked.catalogUrl, endpoint.toString()) != endpoint) {
    throw const FormatException('No eligible OPDS search endpoint');
  }
  validateNovelUrl(endpoint.toString());
  final query = terms.trim();
  if (query.isEmpty || query.length > 128 ||
      query.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw const FormatException('Search must be between 1 and 128 characters');
  }
  final url = endpoint.replace(queryParameters: {'query': query});
  if (url.toString().length > 2048) {
    throw const FormatException('Search address exceeds size limit');
  }
  final loader = fetch ?? ((Uri url) =>
      _fetchValidatedResource(url, 'application/opds+json', maxOpdsBytes));
  final bytes = await loader(url);
  return decodeOpdsPreview(bytes, origin: endpoint);
}

NovelSourceDescriptor _reviewedSource(NovelSourceDescriptor source, DateTime? today) {
  final checked = decodeNovelCatalog(
    utf8.encode(jsonEncode({'schemaVersion': 1, 'sources': [source.toJson()]})),
    today: today,
  ).single;
  if (checked.status != 'active' || checked.format != 'opds2') {
    throw const FormatException('Only reviewed active OPDS 2 sources can be accessed');
  }
  return checked;
}

/// Import is a separate explicit action. The source must still be freshly
/// reviewed, and the selected publication must advertise an eligible TXT link.
Future<NovelBook> importOpdsText(NovelSourceDescriptor source, OpdsPublication publication,
    NovelStore store, {required bool consent, OpdsFetch? fetch, DateTime? today}) async {
  if (!consent) throw const FormatException('Explicit book import consent required');
  final checked = _reviewedSource(source, today);
  final link = publication.openTextUrl;
  if (link == null || sameOriginTextUrl(checked.catalogUrl, link.toString()) != link) {
    throw const FormatException('No eligible open-access TXT link');
  }
  final loader = fetch ?? ((Uri url) => fetchNovelResource(url, 'text/plain', NovelStore.maxBytes));
  final bytes = await loader(link);
  return store.importBook(publication.title, bytes);
}

// Shared bounded transport; callers must acquire consent and validate source/links.
Future<List<int>> fetchNovelResource(Uri url, String mimeType, int maxBytes,
    {bool allowPlainJson = false, bool allowGitHubRawDnsFallback = false}) async {
  validateNovelUrl(url.toString());
  return _fetchValidatedResource(url, mimeType, maxBytes,
      allowPlainJson: allowPlainJson,
      allowGitHubRawDnsFallback: allowGitHubRawDnsFallback);
}

Future<List<int>> downloadNovelCatalog(Uri url) {
  validateNovelUrl(url.toString());
  return _fetchValidatedResource(url, 'application/json', maxNovelCatalogBytes,
      allowPlainJson: true, allowGitHubRawDnsFallback: true);
}

Future<List<InternetAddress>> _resolveGitHubRaw() async {
  // Query only this fixed public name. The imported URL and path stay local.
  final bytes = await _fetchValidatedResource(
      _githubRawDnsUrl, 'application/dns-json', 4096);
  return decodeGitHubRawDnsResponse(bytes);
}

@visibleForTesting
List<InternetAddress> decodeGitHubRawDnsResponse(List<int> bytes) {
  final response = jsonDecode(utf8.decode(bytes));
  if (response is! Map<String, dynamic> ||
      response['Status'] != 0 ||
      response['TC'] != false ||
      response['Answer'] is! List) {
    throw const FormatException('Invalid GitHub Raw DNS response');
  }
  final addresses = <InternetAddress>[];
  for (final answer in response['Answer'] as List) {
    if (answer is! Map<String, dynamic> || answer['type'] != 1) {
      continue;
    }
    final name = answer['name'];
    if (name != _githubRawHost && name != '$_githubRawHost.') {
      continue;
    }
    final data = answer['data'];
    final address = data is String ? InternetAddress.tryParse(data) : null;
    if (address == null || !isPublicPreviewAddress(address)) {
      throw const FormatException('Invalid GitHub Raw DNS address');
    }
    addresses.add(address);
  }
  return addresses;
}

bool _isBenchmarkAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  return address.type == InternetAddressType.IPv4 &&
      bytes[0] == 198 &&
      (bytes[1] == 18 || bytes[1] == 19);
}

/// Resolve and validate every candidate before connecting to any address.
@visibleForTesting
Future<List<InternetAddress>> resolveNovelResourceAddresses(Uri url, {
  required bool allowGitHubRawDnsFallback,
  required Future<List<InternetAddress>> Function(String) lookup,
  required Future<List<InternetAddress>> Function() resolveGitHubRaw,
}) async {
  final literal = InternetAddress.tryParse(url.host);
  var addresses = literal == null ? await lookup(url.host) : [literal];
  // Some network proxies return synthetic addresses in the benchmark range.
  // Only explicitly authorized GitHub Raw requests can retry its fixed name.
  if (allowGitHubRawDnsFallback &&
      url.host == _githubRawHost &&
      addresses.isNotEmpty &&
      addresses.every(_isBenchmarkAddress)) {
    addresses = await resolveGitHubRaw();
  }
  if (addresses.isEmpty || addresses.any((a) => !isPublicPreviewAddress(a))) {
    throw const SocketException('Catalog must resolve to public IPv4 addresses');
  }
  return addresses;
}

// Only called with a validated resource URL or the fixed DNS endpoint.
Future<List<int>> _fetchValidatedResource(Uri url, String mimeType, int maxBytes,
    {bool allowPlainJson = false, bool allowGitHubRawDnsFallback = false}) async {
  final types = {mimeType, if (allowPlainJson && mimeType == 'application/json') 'text/plain'};
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..idleTimeout = _timeout
    ..autoUncompress = false
    ..findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, proxyHost, proxyPort) async {
    if (proxyHost != null || proxyPort != null || uri.origin != url.origin) {
      throw const SocketException('Unexpected catalog connection target');
    }
    final addresses = await resolveNovelResourceAddresses(url,
      allowGitHubRawDnsFallback: allowGitHubRawDnsFallback,
      lookup: (host) => InternetAddress.lookup(host,
        type: InternetAddressType.IPv4).timeout(_timeout),
      resolveGitHubRaw: _resolveGitHubRaw,
    );
    // A custom HttpClient connection factory must supply the TLS socket
    // itself. Connect the checked IP without resolving the name again, then
    // use the original hostname for SNI and normal certificate validation.
    final tcp = await Socket.startConnect(addresses.first, 443);
    var cancelled = false;
    final secured = tcp.socket.then<Socket>((socket) async {
      if (cancelled) {
        socket.destroy();
        throw const SocketException('Catalog connection cancelled');
      }
      final tls = await SecureSocket.secure(socket, host: url.host);
      if (cancelled) {
        tls.destroy();
        throw const SocketException('Catalog connection cancelled');
      }
      return tls;
    });
    return ConnectionTask.fromSocket<Socket>(secured, () {
      cancelled = true;
      tcp.cancel();
      // If TLS completes after cancellation, release it, never use it.
      unawaited(secured.then<void>((socket) => socket.destroy(),
        onError: (Object _, StackTrace __) {}));
    });
  };

  Future<List<int>> read() async {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, types.join(', '));
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.headers.set(HttpHeaders.userAgentHeader, 'Venera OPDS reader');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw FormatException('HTTP ${response.statusCode}: expected 200 (no redirects)');
    }
    if (!types.contains(response.headers.contentType?.mimeType)) {
      throw FormatException('Unexpected content type: ${response.headers.contentType?.mimeType ?? "missing"}');
    }
    if ((response.headers.value(HttpHeaders.contentEncodingHeader) ?? 'identity') != 'identity') {
      throw const FormatException('Expected uncompressed source content');
    }
    if (response.contentLength > maxBytes) {
      throw const FormatException('Response exceeds size limit');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('Response exceeds size limit');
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
