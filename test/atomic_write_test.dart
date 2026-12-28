import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/io.dart' show writeStringAtomic;

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('venera-config-test-');
  });

  tearDown(() => directory.delete(recursive: true));

  test(
    'creates and replaces an entire file without leaving staging files',
    () async {
      final file = File('${directory.path}/settings.json');
      await writeStringAtomic(file.path, '{"value":1}');
      expect(await file.readAsString(), '{"value":1}');

      await writeStringAtomic(file.path, '{"value":2}');
      expect(await file.readAsString(), '{"value":2}');
      expect(await directory.list().map((entry) => entry.path).toList(), [
        file.path,
      ]);
    },
  );

  test(
    'concurrent writes leave one complete value and no staging files',
    () async {
      final file = File('${directory.path}/settings.json');
      const first = '{"value":1}';
      const second = '{"value":2}';
      await Future.wait([
        writeStringAtomic(file.path, first),
        writeStringAtomic(file.path, second),
      ]);
      expect(await file.readAsString(), anyOf(first, second));
      expect(await directory.list().map((entry) => entry.path).toList(), [
        file.path,
      ]);
    },
  );
}
