/// Still frames of a video on the phone (Android MediaMetadataRetriever, see MainActivity.videoFrames): one every
/// two seconds, a new slide only, at most 90 — their text is then read with the on-device OCR. Nothing is uploaded.
library;

import 'package:flutter/services.dart';

const _channel = MethodChannel('uata/video');

/// [(time in ms, JPEG file path)], or null when the video cannot be decoded.
Future<List<(int, String)>?> videoFrames(String videoPath) async {
  final r = await _channel.invokeListMethod<Map>('frames', {'path': videoPath, 'everyMs': 2000, 'max': 90});
  if (r == null) return null;
  return [for (final m in r) ((m['ms'] as num).toInt(), m['path'] as String)];
}
