import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart';
import 'package:venera/foundation/context.dart';
import 'package:venera/components/components.dart';

/// PhotoView's ImageWrapper calls this with its own BuildContext. Keep the
/// MediaQuery/theme dependencies in a child element: a dependency change after
/// the frame arrives must not reset PhotoView's loading state on the same stream.
Widget buildReaderGalleryLoading(
  BuildContext context,
  ImageChunkEvent? event,
) => _ReaderGalleryLoading(event: event);

class _ReaderGalleryLoading extends StatelessWidget {
  const _ReaderGalleryLoading({required this.event});
  final ImageChunkEvent? event;

  @override
  Widget build(BuildContext context) {
    final event = this.event;

    return PhotoView.customChild(
      childSize: MediaQuery.of(context).size,
      initialScale: PhotoViewComputedScale.contained,
      minScale: PhotoViewComputedScale.contained * 1.0,
      maxScale: PhotoViewComputedScale.covered * 10.0,
      backgroundDecoration: BoxDecoration(color: context.colorScheme.surface),
      child: Center(
        child: SizedBox(
          width: 20.0,
          height: 20.0,
          child: CircularProgressIndicator(
            backgroundColor: context.colorScheme.surfaceContainerHigh,
            value: event == null || event.expectedTotalBytes == null
                ? null
                : event.cumulativeBytesLoaded / event.expectedTotalBytes!,
          ),
        ),
      ),
    );
  }
}

// NetworkError already resolves theme and layout inside its own element.
Widget buildReaderGalleryError(
  BuildContext context,
  Object error,
  StackTrace? stackTrace,
  VoidCallback retry,
) => NetworkError(message: error.toString(), retry: retry);
