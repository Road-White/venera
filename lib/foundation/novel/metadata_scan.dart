import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Diagnostics use a known content-addressed identifier, never file paths,
/// exception strings, metadata values, or book text.
enum NovelScanIssueKind { directoryUnreadable, unexpectedEntry, unreadable, invalidMetadata, oversizedMetadata }

class NovelScanIssue {
  const NovelScanIssue(this.kind, {this.recordId});
  final NovelScanIssueKind kind;
  final String? recordId;
}

// Coarse, value-free outcome captured during the real scan; only the import
// missing-record diagnostic uses it.
enum NovelScanPhase { unknown, rootAbsent, rootRejected, listingComplete, listingFailed }

class NovelScanResult<T> {
  NovelScanResult(List<T> records, List<NovelScanIssue> issues, {
    this.phase = NovelScanPhase.unknown, this.sawMetadataCandidate = false,
  })
    : records = List<T>.unmodifiable(records),
      issues = List<NovelScanIssue>.unmodifiable(issues);
  final List<T> records;
  final List<NovelScanIssue> issues;
  final NovelScanPhase phase;
  final bool sawMetadataCandidate;
}

final _recordName = RegExp(r'^[a-f0-9]{64}\.json$');

/// Read each metadata file independently. Retain all successfully parsed
/// entries; callers must surface issues explicitly and may retry this scan.
/// Never create, repair, delete, or rewrite files; never follow entry links.
Future<NovelScanResult<T>> scanNovelMetadata<T>(
  Directory directory,
  T Function(File, String) parse,
  int Function(T, T) compare, {
  required int maxRecordBytes,
}) async {
  final records = <T>[];
  final issues = <NovelScanIssue>[];
  var phase = NovelScanPhase.listingComplete;
  var sawMetadataCandidate = false;
  try {
    final type = await FileSystemEntity.type(directory.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return NovelScanResult(records, issues, phase: NovelScanPhase.rootAbsent);
    }
    if (type != FileSystemEntityType.directory) {
      issues.add(const NovelScanIssue(NovelScanIssueKind.directoryUnreadable));
      return NovelScanResult(records, issues, phase: NovelScanPhase.rootRejected);
    }
    await for (final entity in directory.list(followLinks: false)) {
      if (!entity.path.endsWith('.json')) continue;
      sawMetadataCandidate = true;
      final name = entity.uri.pathSegments.lastWhere(
        (segment) => segment.isNotEmpty, orElse: () => '',
      );
      final recordId = _recordName.hasMatch(name) ? name.substring(0, 64) : null;
      if (entity is! File) {
        issues.add(NovelScanIssue(NovelScanIssueKind.unexpectedEntry, recordId: recordId));
        continue;
      }
      try {
        if (await entity.length() > maxRecordBytes) {
          issues.add(NovelScanIssue(NovelScanIssueKind.oversizedMetadata, recordId: recordId));
          continue;
        }
        // Limit the actual read too, in case a file grows after length().
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in entity.openRead(0, maxRecordBytes + 1)) {
          bytes.add(chunk);
        }
        if (bytes.length > maxRecordBytes) {
          issues.add(NovelScanIssue(NovelScanIssueKind.oversizedMetadata, recordId: recordId));
          continue;
        }
        records.add(parse(entity, utf8.decode(bytes.takeBytes())));
      } on FileSystemException {
        issues.add(NovelScanIssue(NovelScanIssueKind.unreadable, recordId: recordId));
      } on FormatException {
        issues.add(NovelScanIssue(NovelScanIssueKind.invalidMetadata, recordId: recordId));
      } on TypeError {
        issues.add(NovelScanIssue(NovelScanIssueKind.invalidMetadata, recordId: recordId));
      }
    }
  } on FileSystemException {
    phase = NovelScanPhase.listingFailed;
    issues.add(const NovelScanIssue(NovelScanIssueKind.directoryUnreadable));
  }
  records.sort(compare);
  return NovelScanResult(records, issues, phase: phase,
    sawMetadataCandidate: sawMetadataCandidate);
}
