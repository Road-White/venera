import 'dart:async';

import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';

bool validNovelQuery(String query) =>
    query.trim().isNotEmpty &&
    query.trim().length <= 128 &&
    !query.contains(RegExp(r'[\x00-\x1f\x7f]'));

bool supportsNovelDiscovery(NovelSourceDescriptor source) =>
    source.canAccess() &&
    (source.format == 'chapter-json' || source.format == 'opds2');

class NovelSourceBooks {
  const NovelSourceBooks(this.source, {
    this.books = const [], this.publications = const [],
    this.recommendations = const [], this.rankings = const [], this.updates = const [],
    this.remoteMatches = false, this.failed = false, this.truncated = false,
  });

  final NovelSourceDescriptor source;
  final List<OnlineNovel> books;
  final List<OnlineNovel> recommendations;
  final List<OnlineNovel> rankings;
  final List<OnlineNovel> updates;
  final List<OpdsPublication> publications;
  final bool remoteMatches;
  final bool failed;
  final bool truncated;
}

typedef NovelBooksLoader = Future<List<OnlineNovel>> Function(
    NovelSourceDescriptor source);
typedef NovelCatalogLoader = Future<OnlineNovelCatalog> Function(
    NovelSourceDescriptor source);
typedef NovelPreviewLoader = Future<OpdsPreview> Function(
    NovelSourceDescriptor source);
typedef NovelRemoteSearch = Future<OpdsPreview> Function(
    NovelSourceDescriptor source, OpdsPreview preview, String query);

Future<OnlineNovelCatalog> _catalog(NovelSourceDescriptor source) =>
    OnlineNovelClient(source).catalog(consent: true);
Future<OpdsPreview> _preview(NovelSourceDescriptor source) =>
    previewOpds(source, consent: true);
Future<OpdsPreview> _search(NovelSourceDescriptor source, OpdsPreview preview,
    String query) => searchOpds(source, preview, query, consent: true);

/// Only called after the user confirms the displayed list of sources and the
/// exact operation (including the submitted query for OPDS remote searches).
/// No automatic pagination, book contents, images or cross-origin links.
/// Production loaders already enforce timeouts and close their HTTP clients.
class NovelDiscoveryService {
  const NovelDiscoveryService({
    this.booksLoader,
    this.catalogLoader = _catalog,
    this.previewLoader = _preview,
    this.remoteSearch = _search,
  });

  static int _active = 0;
  static final _waiters = <Completer<void>>[];

  static Future<void> _acquire() async {
    if (_active < 4) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
  }

  static void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(); // transfer existing permit
    } else {
      _active--;
    }
  }

  final NovelBooksLoader? booksLoader;
  final NovelCatalogLoader catalogLoader;
  final NovelPreviewLoader previewLoader;
  final NovelRemoteSearch remoteSearch;

  Future<List<NovelSourceBooks>> load(
    List<NovelSourceDescriptor> sources, {
    required bool consent,
    String? query,
    required bool Function() isCurrent,
    required Future<bool> Function(NovelSourceDescriptor) stillPresent,
  }) async {
    if (!consent) throw const FormatException('Explicit source consent required');
    final terms = query?.trim();
    if (query != null && !validNovelQuery(query)) {
      throw const FormatException('Invalid novel search query');
    }
    final eligible = sources.where(supportsNovelDiscovery).toList();
    final results = List<NovelSourceBooks?>.filled(eligible.length, null);
    var next = 0;

    Future<void> worker() async {
      while (isCurrent() && next < eligible.length) {
        final index = next++;
        final source = eligible[index];
        await _acquire();
        try {
          if (!isCurrent() || !await stillPresent(source) || !isCurrent() ||
              !supportsNovelDiscovery(source)) continue;
          if (source.format == 'chapter-json') {
            final loadBooks = booksLoader;
            if (loadBooks != null) {
              final books = await loadBooks(source);
              if (isCurrent()) results[index] = NovelSourceBooks(source, books: books);
            } else {
              final catalog = await catalogLoader(source);
              if (isCurrent()) results[index] = NovelSourceBooks(source,
                books: catalog.books, recommendations: catalog.recommendations,
                rankings: catalog.rankings, updates: catalog.updates);
            }
          } else {
            final preview = await previewLoader(source);
            if (!isCurrent()) return;
            var remote = false;
            var data = preview;
            if (terms != null && preview.searchEndpoint != null) {
              if (!await stillPresent(source) || !isCurrent() ||
                  !supportsNovelDiscovery(source)) continue;
              data = await remoteSearch(source, preview, terms);
              remote = true;
            }
            if (isCurrent()) results[index] = NovelSourceBooks(source,
              publications: data.publications,
              remoteMatches: remote, truncated: data.truncated);
          }
        } catch (_) {
          // Do not surface raw remote exceptions (which may include a query).
          if (isCurrent()) results[index] = NovelSourceBooks(source, failed: true);
        } finally {
          _release();
        }
      }
    }

    await Future.wait(List.generate(4, (_) => worker()));
    if (!isCurrent()) return const [];
    return results.whereType<NovelSourceBooks>().toList(growable: false);
  }
}
