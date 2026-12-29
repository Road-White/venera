/// A download plan is valid only if every requested chapter has a nonempty
/// image list. Never treat an interrupted metadata fetch as a complete plan.
List<String> requestedImageChapters(Iterable<String>? available, List<String>? requested) {
  if (available == null) return const [''];
  final ids = available.toList();
  final selected = requested == null ? ids : ids.where(requested.contains).toList();
  if (selected.isEmpty || selected.toSet().length != selected.length ||
      (requested != null && (requested.toSet().length != requested.length ||
          requested.any((id) => !selected.contains(id))))) {
    throw const FormatException('No valid chapters selected for download');
  }
  return selected;
}

List<String> checkedImageList(List<String> images) {
  if (images.isEmpty || images.any((image) => image.trim().isEmpty)) {
    throw const FormatException('The source returned an empty or invalid image list');
  }
  return List.of(images);
}

bool isCompleteImagePlan(Map<String, List<String>>? plan, List<String> expected) {
  if (plan == null || expected.isEmpty || plan.length != expected.length) return false;
  final keys = plan.keys.toList();
  for (var i = 0; i < expected.length; i++) {
    if (keys[i] != expected[i]) return false;
    final images = plan[keys[i]]!;
    if (images.isEmpty || images.any((image) => image.trim().isEmpty)) return false;
  }
  return true;
}

/// Collect into a temporary map. Errors and interruptions never publish
/// partial lists to the task's persistent state.
Future<Map<String, List<String>>> collectImagePlan({
  required List<String> expected,
  required Future<List<String>> Function(String id, int position, int total) fetch,
  required bool Function() running,
}) async {
  if (expected.isEmpty || expected.toSet().length != expected.length) {
    throw const FormatException('Invalid download plan');
  }
  final pending = <String, List<String>>{};
  for (var i = 0; i < expected.length; i++) {
    if (!running()) throw const DownloadPlanInterrupted();
    final id = expected[i];
    final images = await fetch(id, i, expected.length);
    if (!running()) throw const DownloadPlanInterrupted();
    pending[id] = checkedImageList(images);
  }
  return pending;
}

class DownloadPlanInterrupted implements Exception {
  const DownloadPlanInterrupted();
}

/// Old partial or incompatible serialized states are not allowed to complete.
bool validImageCursor(Map<String, List<String>> plan, int chapter, int index, int count) {
  if (chapter < 0 || chapter > plan.length || index < 0 || count < 0) return false;
  final lists = plan.values.toList();
  if (chapter == lists.length && index != 0) return false;
  if (chapter < lists.length && index > lists[chapter].length) return false;
  final expected = lists.take(chapter).fold(0, (sum, images) => sum + images.length) + index;
  return count == expected;
}
