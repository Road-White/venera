/// Optional, source-provided metadata. No field authorizes a network request.
/// Covers are only hints; rendering requires separate authorized fetching.
class NovelBookMetadata {
  const NovelBookMetadata({this.description, this.tags = const [],
    this.latestChapter, this.status, this.coverUrl, this.canonicalWorkId});

  final String? description;
  final List<String> tags;
  final String? latestChapter;
  final String? status;
  final Uri? coverUrl;
  final String? canonicalWorkId;

  Map<String, Object> toJson() => {
    if (description != null) 'description': description!,
    if (tags.isNotEmpty) 'tags': tags,
    if (latestChapter != null) 'latestChapter': latestChapter!,
    if (status != null) 'status': status!,
    if (coverUrl != null) 'coverUrl': coverUrl.toString(),
    if (canonicalWorkId != null) 'canonicalWorkId': canonicalWorkId!,
  };

  static const fields = {'description', 'tags', 'latestChapter', 'status',
    'coverUrl', 'canonicalWorkId'};

  factory NovelBookMetadata.decode(Map<String, dynamic> data, Uri base) {
    String? optional(String key, int max) {
      final value = data[key];
      if (value is! String || value.trim().isEmpty || value.length > max ||
          value.contains(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'))) {
        return null;
      }
      return value.trim();
    }
    final rawId = optional('canonicalWorkId', 200);
    // Require namespace plus identifier; never treat a source-local book ID
    // as proof of a cross-source work match.
    final workId = rawId != null &&
        RegExp(r'^[A-Za-z][A-Za-z0-9._-]{1,30}:[A-Za-z0-9._:-]{1,160}$').hasMatch(rawId)
        ? rawId : null;
    final status = optional('status', 20);
    final rawTags = data['tags'];
    final tags = rawTags is List ? rawTags.take(20).whereType<String>()
      .map((tag) => tag.trim()).where((tag) => tag.isNotEmpty && tag.length <= 80 &&
        !tag.contains(RegExp(r'[\x00-\x1f\x7f]'))).toSet().toList() : <String>[];
    Uri? cover;
    final href = optional('coverUrl', 2048);
    if (href != null && !href.contains(RegExp(r'[\s\\]'))) {
      try {
        final candidate = base.resolve(href);
        if (candidate.scheme == 'https' && candidate.origin == base.origin &&
            candidate.userInfo.isEmpty && !candidate.authority.contains('@') &&
            !candidate.hasQuery && !candidate.hasFragment) cover = candidate;
      } on FormatException { /* Invalid optional metadata. */ }
    }
    return NovelBookMetadata(description: optional('description', 4000),
      tags: List.unmodifiable(tags), latestChapter: optional('latestChapter', 300),
      status: status == 'ongoing' || status == 'completed' ? status : null,
      coverUrl: cover, canonicalWorkId: workId);
  }
}
