/// UATA Lite only: clean a chart picture before the (shared) chart reader sees it.
///
/// Trading pages put wide coloured buttons and tags on top of the chart — Pocket Option's green «شحن الحساب»
/// (deposit) button, the price tag on the axis. They have the candles' colours, so the reader joins them to the
/// newest candles under them and then drops the joined block as "too wide": the newest candles go missing.
/// Here such boxes (wide, short, filled, much wider than a candle body) are painted with the chart's
/// background colour. Thin indicator lines are never touched (they are not filled boxes), and candles stay as
/// they are. The picture keeps its size, so a crop chosen on it still fits.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as im;

import '../core/engine_api.dart';
import '../core/image_prep.dart' show readAllBytes;
import '../engine/vision/candles.dart' show backgroundColor, colourMasks;
import '../engine/vision/imgops.dart';
import '../platform/screen_capture.dart';

/// The boxes (x, y, w, h) that look like buttons or tags in candle colours.
List<(int, int, int, int)> uiBoxes(RgbImage img) {
  final hsv = toHsv(img);
  final (bull, bear) = colourMasks(img, hsv);
  final boxes = <(int, int, int, int)>[];
  for (final m in [bull, bear]) {
    final comps = components8(m).components;
    // a candle body is taller than wide (or about square); its usual width tells how wide a candle can be
    final bodyW = [for (final c in comps) if (c.h >= c.w && c.h >= 4) c.w]..sort();
    final candleW = bodyW.isEmpty ? 8 : bodyW[bodyW.length ~/ 2];
    final minW = [40, img.width ~/ 33, candleW * 3].reduce((a, b) => a > b ? a : b);
    for (final c in comps) {
      if (c.w < minW || c.h < 12 || c.w < c.h * 1.5) continue;
      if (c.area < c.w * c.h * 0.6) continue; // lines and line-shaped indicators are not filled boxes
      boxes.add((c.x, c.y, c.w, c.h));
    }
  }
  return boxes;
}

/// The cleaned PNG, or null when nothing needed cleaning (or the bytes are not a picture).
Uint8List? cleanChartPng(Uint8List data) {
  final d = im.decodeImage(data);
  if (d == null) return null;
  final rgbImg = d.convert(numChannels: 3);
  final img = RgbImage(rgbImg.width, rgbImg.height, Uint8List.fromList(rgbImg.getBytes(order: im.ChannelOrder.rgb)));
  final boxes = uiBoxes(img);
  if (boxes.isEmpty) return null;
  final (b, g, r) = backgroundColor(img);
  const pad = 2; // the button's soft edge
  for (final (x, y, w, h) in boxes) {
    final x0 = (x - pad).clamp(0, img.width), x1 = (x + w + pad).clamp(0, img.width);
    final y0 = (y - pad).clamp(0, img.height), y1 = (y + h + pad).clamp(0, img.height);
    for (var yy = y0; yy < y1; yy++) {
      for (var xx = x0; xx < x1; xx++) {
        rgbImg.setPixelRgb(xx, yy, r, g, b);
      }
    }
  }
  return im.encodePng(rgbImg, level: 6);
}

/// [cleanChartPng] in a background isolate; the original bytes when nothing changed.
Future<Uint8List> cleanChartPngAsync(Uint8List data) async =>
    await Isolate.run<Uint8List?>(() => cleanChartPng(data)) ?? data;

/// A picked chart picture, cleaned (same size, so the chosen crop still fits).
Future<UploadFile> cleanChartUpload(UploadFile f) async {
  final data = await readAllBytes(f);
  final out = await cleanChartPngAsync(data);
  if (identical(out, data)) return UploadFile(name: f.name, length: data.length, openRead: () => Stream.value(data));
  final name = '${f.name.replaceFirst(RegExp(r'\.[^.]*$'), '')}.png';
  return UploadFile(name: name, length: out.length, openRead: () => Stream.value(out));
}

/// The screen pictures of the live strip, cleaned before the chart reader reads them.
class LiteCleanScreenSource implements ScreenSource {
  LiteCleanScreenSource(this.inner);
  final ScreenSource inner;
  @override
  Future<bool> start() => inner.start();
  @override
  Future<Uint8List?> capture() async {
    final png = await inner.capture();
    return png == null ? null : await cleanChartPngAsync(png);
  }

  @override
  Future<bool> running() => inner.running();
  @override
  Future<void> stop() => inner.stop();
}
