import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:ism_video_reel_player/utils/media_util.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

/// Callback for compression progress
typedef ProgressCallback = void Function(double progress);

/// Upload-path compressor for create-post / resubmit.
///
/// **Reel targets (reuse later):** aim ~2–4 Mbps / 720p-class via
/// [VideoQuality.MediumQuality] — not a flat 2–3 MB file. Prefer skipping
/// when [MediaUtil.isVideoWithinReelExportBudget] is already true after
/// editor/mux export (one encode pass only).
class MediaCompressor {
  /// Compresses an image or video based on the [isVideo] flag.
  /// Returns a new [File] or null if compression fails.
  ///
  /// When [skipIfWithinReelBudget] is true (default for videos), returns the
  /// original file without re-encoding if average bitrate is already on target.
  static Future<File?> compressMedia(
    File file, {
    required bool isVideo,
    ProgressCallback? onProgress,
    bool skipIfWithinReelBudget = true,
  }) async {
    if (isVideo) {
      return await _compressVideo(
        file,
        onProgress,
        skipIfWithinReelBudget: skipIfWithinReelBudget,
      );
    } else {
      return await _compressImage(file);
    }
  }

  /// Compresses image using
  static Future<File?> _compressImage(File file) async {
    try {
      final dir = await getTemporaryDirectory();
      final targetPath = path.join(
          dir.path, 'img_${DateTime.now().millisecondsSinceEpoch}.jpg');

      final result = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        targetPath,
        quality: 75, // Adjust for size vs quality (60–80 is good)
        format: CompressFormat.jpeg,
      );

      return result != null ? File(result.path) : null;
    } catch (e) {
      debugPrint('Image compression failed: $e');
      return null;
    }
  }

  /// Compresses video using `video_compress` (Medium ≈ 720p-class reel target).
  static Future<File?> _compressVideo(
    File file,
    ProgressCallback? onProgress, {
    bool skipIfWithinReelBudget = true,
  }) async {
    try {
      if (skipIfWithinReelBudget &&
          await MediaUtil.isVideoWithinReelExportBudget(file.path)) {
        debugPrint(
          'MediaCompressor: skip video compress (already within reel budget) '
          '${file.path}',
        );
        onProgress?.call(100);
        return file;
      }

      final sw = Stopwatch()..start();
      final beforeMb = (await file.length()) / (1024 * 1024);
      // Unsubscribe in finally — compressVideo can throw mid-flight.
      final subscription =
          VideoCompress.compressProgress$.subscribe((progress) {
        debugPrint('Video compression progress: $progress');
        if (onProgress != null) onProgress(progress);
      });
      try {
        // MediumQuality ≈ reel mezzanine (~2–4 Mbps / 720p-class), not archival.
        final info = await VideoCompress.compressVideo(
          file.path,
          quality: VideoQuality.MediumQuality,
          deleteOrigin: false,
        );
        if (onProgress != null) onProgress(100);
        final out = info?.file;
        if (out != null) {
          final afterMb = (await out.length()) / (1024 * 1024);
          debugPrint(
            'MediaCompressor: video ${beforeMb.toStringAsFixed(2)}MB → '
            '${afterMb.toStringAsFixed(2)}MB in ${sw.elapsedMilliseconds}ms',
          );
        }
        return out;
      } finally {
        subscription.unsubscribe();
      }
    } catch (e) {
      debugPrint('Video compression failed: $e');
      return null;
    }
  }

  /// Dispose video compressor resources after you're done (recommended)
  static void dispose() {
    VideoCompress.dispose();
  }
}
