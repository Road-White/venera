import 'dart:async' show Future, StreamController, scheduleMicrotask;
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui show Codec;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/log.dart';

abstract class BaseImageProvider<T extends BaseImageProvider<T>>
    extends ImageProvider<T> {
  const BaseImageProvider();

  static const int maxImagePixel = 2560 * 1440;

  static TargetImageSize _getTargetSize(int width, int height) {
    // ignore invalid size
    if (width <= 0 || height <= 0) {
      return TargetImageSize(width: width, height: height);
    }
    // ignore too wide or too tall image
    final imageRatio = width / height;
    if (imageRatio > 2 || imageRatio < 0.5) {
      return TargetImageSize(width: width, height: height);
    }
    // resize if too large
    if (width * height > maxImagePixel) {
      final ratio = sqrt(maxImagePixel / (width * height));
      return TargetImageSize(width: (width * ratio).round(), height: (height * ratio).round());
    }
    return TargetImageSize(width: width, height: height);
  }

  @override
  ImageStreamCompleter loadImage(T key, ImageDecoderCallback decode) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadBufferAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: 1.0,
      informationCollector: () sync* {
        yield DiagnosticsProperty<ImageProvider>(
          'Image provider: $this \n Image key: $key',
          this,
          style: DiagnosticsTreeStyle.errorProperty,
        );
      },
    );
  }

  Future<ui.Codec> _loadBufferAsync(
    T key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    final diagnosticPage = comicCiDiagnostics ? comicCiDiagnosticPage : null;
    try {
      if (diagnosticPage != null) {
        comicCiTrace(diagnosticPage, 'load-start');
      }
      int retryTime = 1;

      bool stop = false;

      chunkEvents.onCancel = () {
        stop = true;
        if (diagnosticPage != null) {
          // Stream subscription can end normally after close, too.
          comicCiTrace(diagnosticPage, 'chunk-listener-end');
        }
      };

      Uint8List? data;

      while (data == null && !stop) {
        try {
          data = await load(chunkEvents, () {
            if (stop) {
              throw const _ImageLoadingStopException();
            }
          });
        } on _ImageLoadingStopException {
          rethrow;
        } catch (e) {
          if (e.toString().contains("Invalid Status Code: 404")) {
            rethrow;
          }
          if (e.toString().contains("Invalid Status Code: 403")) {
            rethrow;
          }
          if (e.toString().contains("handshake")) {
            if (retryTime < 5) {
              retryTime = 5;
            }
          }
          retryTime <<= 1;
          if (retryTime > (1 << 3) || stop) {
            rethrow;
          }
          await Future.delayed(Duration(seconds: retryTime));
        }
      }

      if (stop) {
        throw const _ImageLoadingStopException();
      }

      if (data!.isEmpty) {
        throw Exception("Empty image data");
      }

      try {
        if (diagnosticPage != null) {
          comicCiTrace(diagnosticPage, 'buffer-start');
        }
        final buffer = await ImmutableBuffer.fromUint8List(data);
        if (diagnosticPage != null) {
          comicCiTrace(diagnosticPage, 'codec-start');
        }
        final codec = await decode(
          buffer,
          getTargetSize: enableResize ? _getTargetSize : null,
        );
        if (diagnosticPage != null) {
          comicCiTrace(diagnosticPage, 'codec-ready');
          return _ComicCiCodec(codec, diagnosticPage);
        }
        return codec;
      } catch (e) {
        await CacheManager().delete(this.key);
        if (data.length < 2 * 1024) {
          // data is too short, it's likely that the data is text, not image
          try {
            var text =
                const Utf8Codec(allowMalformed: false).decoder.convert(data);
            throw Exception("Expected image data, but got text: $text");
          } catch (e) {
            // ignore
          }
        }
        rethrow;
      }
    } on _ImageLoadingStopException {
      rethrow;
    } catch (e, s) {
      if (diagnosticPage != null) {
        comicCiTrace(diagnosticPage, 'error');
      }
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      Log.error("Image Loading", e, s);
      rethrow;
    } finally {
      chunkEvents.close();
    }
  }

  Future<Uint8List> load(
    StreamController<ImageChunkEvent> chunkEvents,
    void Function() checkStop,
  );

  // Only ReaderImageProvider may opt in to the disposable CBZ trace.
  String? get comicCiDiagnosticPage => null;

  String get key;

  @override
  bool operator ==(Object other) {
    return other is BaseImageProvider<T> && key == other.key;
  }

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() {
    return "$runtimeType($key)";
  }

  bool get enableResize => false;
}

typedef FileDecoderCallback = Future<ui.Codec> Function(Uint8List);

class _ImageLoadingStopException implements Exception {
  const _ImageLoadingStopException();
}

// Compile-time opt-in of disposable CI APKs; ordinary builds skip all tracing.
const comicCiDiagnostics = bool.fromEnvironment('VENERA_COMIC_CI_DIAGNOSTICS');

void comicCiTrace(String page, String phase) {
  if (comicCiDiagnostics) {
    debugPrint('VENERA_COMIC_DIAG page=$page phase=$phase');
  }
}

// Keeps the existing image stream and forwards the codec's exact frame,
// metadata and disposal to Flutter; no additional frame requests/listeners.
class _ComicCiCodec implements ui.Codec {
  _ComicCiCodec(this._codec, this._page);

  final ui.Codec _codec;
  final String _page;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<FrameInfo> getNextFrame() async {
    comicCiTrace(_page, 'frame-start');
    try {
      final frame = await _codec.getNextFrame();
      comicCiTrace(_page, 'frame-done');
      return frame;
    } catch (_) {
      comicCiTrace(_page, 'frame-error');
      rethrow;
    }
  }

  @override
  void dispose() => _codec.dispose();
}
