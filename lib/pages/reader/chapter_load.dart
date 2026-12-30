import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/translations.dart';

/// One keyed chapter. Rebuilding the reader must not repeat a source request.
class ChapterLoad extends StatefulWidget {
  const ChapterLoad({
    super.key,
    required this.load,
    required this.onLoading,
    required this.onFinished,
    required this.onBackgroundTap,
    required this.builder,
  });

  final Future<Res<List<String>>> Function() load;
  final VoidCallback onLoading;
  final ValueChanged<List<String>?> onFinished;
  final VoidCallback onBackgroundTap;
  final WidgetBuilder builder;

  @override
  State<ChapterLoad> createState() => _ChapterLoadState();
}

class _ChapterLoadState extends State<ChapterLoad> {
  Timer? _deadline;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  void _start() {
    if (!mounted || _deadline != null) return;
    _error = null;
    widget.onLoading();
    // A source Future cannot be cancelled. Only its own active deadline
    // may accept a result, even after a retry of the very same chapter.
    late final Timer attempt;
    void finish(Res<List<String>> result) {
      if (!mounted || _deadline != attempt) return;
      attempt.cancel();
      final pages = result.dataOrNull;
      var message = result.errorMessage;
      if (message != null && message.trim().isEmpty) {
        message = 'Failed to load chapter'.tl;
      }
      if (pages == null || pages.isEmpty) {
        message ??= 'This chapter has no pages'.tl;
      }
      setState(() {
        _deadline = null;
        _error = message;
      });
      widget.onFinished(message == null ? pages : null);
    }

    attempt = Timer(const Duration(seconds: 30), () {
      finish(Res.error('Chapter loading timed out'.tl));
      Log.warning('Reader', 'Chapter page list timed out after 30 seconds');
    });
    _deadline = attempt;
    Future.sync(widget.load).then<void>(
      finish,
      onError: (Object error, StackTrace stack) {
        finish(Res.error(error.toString()));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_deadline != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onBackgroundTap,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return GestureDetector(
        onTap: widget.onBackgroundTap,
        child: SizedBox.expand(
          child: NetworkError(
            message: _error!,
            retry: () {
              if (!mounted || _error == null) return;
              setState(_start);
            },
          ),
        ),
      );
    }
    return widget.builder(context);
  }
}
