@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:uata_app/core/engine_api.dart';
import 'package:uata_app/engine/local/local_engine_api.dart';

void main() {
  late Directory dir;
  late LocalEngine engine;
  late LocalEngineApi api;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('uata_video');
    engine = await LocalEngine.open(dir.path, (v) => File('assets/schema/schema_v$v.sql').readAsString());
    api = LocalEngineApi(engine);
  });
  tearDown(() {
    engine.close();
    dir.deleteSync(recursive: true);
  });

  UploadFile video(String name) {
    final b = [...name.codeUnits, ...List<int>.generate(4000, (i) => i % 251)];
    return UploadFile(name: name, length: b.length, openRead: () => Stream.value(b));
  }

  test('a video uploaded on the phone: speech → timed pieces → rules awaiting approval, searchable', () async {
    String? seenPath;
    engine.speech = (path) async {
      seenPath = path;
      expect(File(path).existsSync(), isTrue); // the video is on disk for the recogniser
      return [
        (startMs: 1000, endMs: 4000, text: 'مرحباً بكم في درس اليوم.'),
        (startMs: 65000, endMs: 70000, text: 'إذا كان مؤشر القوة النسبية في منطقة التشبع البيعي عند الدعم فادخل صفقة شراء لمدة دقيقتين.'),
        (startMs: 130000, endMs: 136000, text: 'When RSI is overbought near resistance, sell for 3 minutes.'),
      ];
    };
    final src = await api.uploadFile(video('lesson.mp4'));
    expect(src['kind'], 'video');
    expect(src['extraction_status'], 'done');
    expect(File(seenPath!).existsSync(), isFalse); // the temporary copy is removed
    final report = src['report'] as Map;
    final rules = ((report['extracted'] as Map)['rules'] as List).cast<Map>();
    expect(rules, hasLength(2));
    expect(rules.map((r) => r['location']), containsAll(['01:05', '02:10'])); // where in the video
    await api.decideReport(report['id'] as int, 'approve');
    expect((await api.search('RSI oversold support', approvedOnly: true)).first['source_title'], 'lesson.mp4');
  });

  test('no recogniser in this build, or no speech: the video is kept and the reason is shown', () async {
    final kept = await api.uploadFile(video('a.mp4'));
    expect(kept['extraction_status'], 'unsupported_yet');
    engine.speech = (path) async => [];
    final silent = await api.uploadFile(video('b.mov'));
    expect(silent['extraction_status'], 'failed');
    expect(silent['notes'], contains('no speech'));
    engine.speech = (path) async => null;
    final broken = await api.uploadFile(video('c.mkv'));
    expect(broken['notes'], contains('failed'));
    var listened = 0;
    engine.speech = (path) async {
      listened++;
      return [];
    };
    await expectLater(api.uploadFile(video('c.mkv')), throwsA(isA<EngineException>()));
    expect(listened, 0); // a duplicate is refused before the slow listening
  });

  test('a silent video with text on its screen: the frames are read (same slide once), rules without buy/sell words', () async {
    final shots = <String>[];
    engine.videoFrames = (path) async {
      expect(File(path).existsSync(), isTrue);
      final out = <(int, String)>[];
      for (final (ms, name) in const [(0, 'a'), (2000, 'b'), (8000, 'c')]) {
        final f = File('${dir.path}/$name.jpg')..writeAsStringSync(name);
        shots.add(f.path);
        out.add((ms, f.path));
      }
      return out;
    };
    final screen = {
      'a': 'RSI below 30 at support',
      'b': 'RSI below 30 at support zone', // the same slide, read a little differently
      'c': 'Price closes above the Ichimoku cloud',
    };
    engine.pageOcr = (image, ext) async => screen[String.fromCharCodes(image)]!;
    engine.speech = (path) async => []; // music only
    final text = await api.transcribeVideoText(video('silent.mp4'));
    expect(text, 'RSI below 30 at support\nPrice closes above the Ichimoku cloud');
    expect(shots.every((p) => !File(p).existsSync()), isTrue); // the frames are removed
    final src = await api.uploadFile(video('silent2.mp4'));
    expect(src['extraction_status'], 'done');
    final rules = (((src['report'] as Map)['extracted'] as Map)['rules'] as List).cast<Map>();
    expect([for (final r in rules) r['actions']], [
      ['act_buy'],
      ['act_buy']
    ]);
    expect(rules.first['location'], '00:00 · inferred');
    expect(rules.last['location'], '00:08 · inferred');
  });

  test('the same slide read twice by the OCR counts once', () {
    expect(screenTextRepeats('', 'abc'), isFalse);
    expect(screenTextRepeats('RSI below 30', 'RSI below 30'), isTrue);
    expect(screenTextRepeats('RSI below 30 at support', 'rsi below 30 at support zone'), isTrue); // 5 of 6 words
    expect(screenTextRepeats('RSI below 30', 'RSI below 30 then buy the next candle'), isFalse);
    expect(screenTextRepeats('RSI below 30 at support zone now', 'RSI below 30 at support zone'), isTrue);
    expect(screenTextRepeats('RSI below 30', 'Ichimoku cloud above'), isFalse);
  });
}
