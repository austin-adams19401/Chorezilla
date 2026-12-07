import 'package:flutter/material.dart';

/// Full-screen proof photo with pinch-to-zoom and pan.
///
/// Uses [InteractiveViewer] so parents can inspect a kid's photo without
/// adding an image-viewer dependency.
class ProofPhotoPage extends StatelessWidget {
  const ProofPhotoPage({super.key, required this.image, this.note});

  final ImageProvider image;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final trimmed = note?.trim();
    final hasNote = trimmed != null && trimmed.isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Photo proof'),
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  panEnabled: true,
                  scaleEnabled: true,
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: Image(
                      image: image,
                      fit: BoxFit.contain,
                      semanticLabel: 'Proof photo. Pinch to zoom.',
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return const Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        );
                      },
                      errorBuilder: (_, _, _) => const Center(
                        child: Text(
                          'Could not load photo',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (hasNote)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Text(
                  '"$trimmed"',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
