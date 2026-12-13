import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:uata_app/engine/vision/candles.dart';
import 'package:uata_app/engine/vision/imgops.dart';
import 'package:uata_app/lite/chart_clean.dart';
import 'package:uata_app/platform/screen_capture.dart';

RgbImage _rgb(Uint8List b) {
  final d = im.decodeImage(b)!.convert(numChannels: 3);
  return RgbImage(d.width, d.height, d.getBytes(order: im.ChannelOrder.rgb));
}

(int, int) _count(Uint8List png) {
  final (c, _) = detectCandles(_rgb(png));
  return (c.length, missingSlots([for (final k in c) k.x]));
}

class _Fixed implements ScreenSource {
  _Fixed(this.png);
  final Uint8List png;
  @override
  Future<Uint8List?> capture() async => png;
  @override
  Future<bool> running() async => true;
  @override
  Future<bool> start() async => true;
  @override
  Future<void> stop() async {}
}

void main() {
  Uint8List chart(int i) => File('test/fixtures/charts/pocket_option_$i.png').readAsBytesSync();

  test('the green deposit button no longer hides the newest candles (Pocket Option)', () {
    final raw = chart(3);
    expect(_count(raw), (97, 4)); // the shared reader alone: 4 newest candles lost under the button
    final boxes = uiBoxes(_rgb(raw));
    expect(boxes.any((b) => b.$1 > 1700 && b.$1 < 1750 && b.$2 < 120 && b.$3 > 250), isTrue); // the deposit button
    final clean = cleanChartPng(raw)!;
    expect(_count(clean), (101, 0));
  });

  test('cleaning keeps the other charts as they were read', () {
    for (final (i, n) in [(1, 125), (2, 75)]) {
      final clean = cleanChartPng(chart(i)) ?? chart(i);
      expect(_count(clean).$1, n, reason: 'chart $i');
    }
  });

  test('a picture without buttons is left unchanged; the live strip gets cleaned pictures', () async {
    final plain = im.Image(width: 200, height: 120)..clear(im.ColorRgb8(20, 24, 32));
    im.fillRect(plain, x1: 50, y1: 30, x2: 58, y2: 90, color: im.ColorRgb8(30, 200, 90)); // one candle body
    final png = im.encodePng(plain);
    expect(cleanChartPng(png), isNull);
    expect(await LiteCleanScreenSource(_Fixed(png)).capture(), same(png));
    final cleaned = await LiteCleanScreenSource(_Fixed(chart(3))).capture();
    expect(_count(cleaned!), (101, 0));
  });
}
