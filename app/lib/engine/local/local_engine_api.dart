/// The engine running entirely on the phone / tablet — same [EngineApi] as the computer engine, so every
/// screen works unchanged. Nothing leaves the device. Features not available on the phone yet (knowledge
/// library, educational videos, encrypted backups, companion pairing) are reported in [capabilities] so the
/// UI hides them; calling them anyway returns 501 — never a fake result.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../core/engine_api.dart';
import '../knowledge/extract.dart' as kx;
import '../knowledge/pdf_text.dart' show PdfPageImage;
import '../strategy/datasets.dart' as ds;
import '../strategy/discovery.dart' as disc;
import '../strategy/features.dart' show FeatureSet;
import '../vision/axis.dart' show LineOcr;

import 'backup.dart';
import 'chart_inputs.dart';
import 'db.dart';
import 'knowledge_service.dart';
import 'services.dart';
import 'settings.dart';

/// Video file path → timed speech (null: recognition failed).
typedef SpeechToText = Future<List<kx.Cue>?> Function(String videoPath);

/// Video file path → still frames [(ms, JPEG path)] (null: the video cannot be decoded).
typedef VideoFrames = Future<List<(int, String)>?> Function(String videoPath);

/// Image file bytes (+ extension: jpg / png) → its text (Arabic and English).
typedef PageOcr = Future<String> Function(Uint8List image, String ext);

class LocalEngine {
  LocalEngine._(this.root, this.db, this.schema, [this.ocr]) {
    settings = SettingsStore(db);
    control = ControlService(db);
    records = RecordsService(db);
    strategies = StrategyService(db, filesDir);
    signals = SignalService(records, strategies, settings);
    stats = StatsService(db);
    knowledge = KnowledgeService(db, filesDir);
    charts = ChartInputService(db, filesDir, signals, knowledge: knowledge, ocr: ocr);
  }

  final String root;

  /// On-device OCR for price-axis labels (Tesseract on Android); null in tests / where unavailable.
  final LineOcr? ocr;

  /// On-device speech recognition for videos (Whisper on Android); null where unavailable.
  SpeechToText? speech;

  /// On-device OCR of whole images (text inside PDFs: scanned pages, pictures); null where unavailable.
  PageOcr? pageOcr;

  /// Still frames of a video (its on-screen text is read with [pageOcr]); null where unavailable.
  VideoFrames? videoFrames;
  final LocalDb db;
  final SchemaLoader schema;
  late final SettingsStore settings;
  late final ControlService control;
  late final RecordsService records;
  late final StrategyService strategies;
  late final SignalService signals;
  late final StatsService stats;
  late final ChartInputService charts;
  late final KnowledgeService knowledge;
  final notices = <Map<String, dynamic>>[];

  String get filesDir => '$root/files';
  String get backupsDir => '$root/backups';

  List<Map<String, dynamic>> listBackups() {
    final d = Directory(backupsDir);
    if (!d.existsSync()) return [];
    final files = d.listSync().whereType<File>().where((f) => f.path.endsWith('.uatabak')).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    return [for (final f in files) {'name': f.uri.pathSegments.last, 'size_bytes': f.lengthSync()}];
  }

  File backupFile(String name) {
    final base = name.split(RegExp(r'[\\/]')).last; // never a path outside the backups folder
    final f = File('$backupsDir/$base');
    if (!base.endsWith('.uatabak') || !f.existsSync()) throw EngineException(404, 'backup not found');
    return f;
  }

  /// Encrypted backup of everything: database (signals, results, strategies, tests, settings, audit) + files.
  Future<Map<String, dynamic>> createBackup(String passphrase) async {
    if (passphrase.length < minPassphrase) throw EngineException(400, 'passphrase must be at least $minPassphrase characters');
    Directory(backupsDir).createSync(recursive: true);
    final stamp = utcnow().replaceAll(':', '').replaceAll('-', '').split('.').first;
    final dest = '$backupsDir/uata-backup-$stamp.uatabak';
    final tmp = Directory(root).createTempSync('backup_');
    try {
      final dbCopy = '${tmp.path}/uata.sqlite3';
      db.copyTo(dbCopy);
      final manifest = <String, dynamic>{
        'format': 1, 'created_at': utcnow(), 'engine_version': '0.1.0', 'schema_version': db.schemaVersion(), 'created_on': 'phone',
      };
      final zip = '${tmp.path}/payload.zip';
      final count = await writePayload(zip, dbCopy, filesDir, manifest);
      await encryptFile(zip, '$dest.part', passphrase);
      File('$dest.part').renameSync(dest);
      db.session((d) => audit(d, 'user', 'backup.create', {'file': dest.split('/').last, 'files': count}));
    } finally {
      tmp.deleteSync(recursive: true);
    }
    final f = File(dest);
    return {'name': f.uri.pathSegments.last, 'size_bytes': f.lengthSync()};
  }

  /// Replace all local data with a backup (from this phone or from the computer) after validating it fully.
  Future<Map<String, dynamic>> restoreBackup(List<int> bytes, String name, String passphrase) async {
    control.stop(reason: 'restore');
    final tmp = Directory(root).createTempSync('restore_');
    try {
      final enc = File('${tmp.path}/in.uatabak')..writeAsBytesSync(bytes, flush: true);
      final zip = '${tmp.path}/payload.zip';
      await decryptFile(enc.path, zip, passphrase);
      final x = '${tmp.path}/x';
      final manifest = await extractPayload(zip, x);
      if (!sqliteIntegrityOk('$x/uata.sqlite3')) throw BackupException('database in backup failed integrity check');
      final version = await db.replaceWith('$x/uata.sqlite3', schema);
      final files = Directory(filesDir);
      if (files.existsSync()) files.deleteSync(recursive: true);
      final restoredFiles = Directory('$x/files');
      if (restoredFiles.existsSync()) {
        restoredFiles.renameSync(filesDir);
      } else {
        files.createSync(recursive: true);
      }
      strategies.clearCache();
      db.session((d) => knowledge.retriever.reindexMissing(d, utcnow())); // e.g. a backup from an older version
      db.session((d) => audit(d, 'user', 'backup.restore', {'file': name, 'from_schema': manifest['schema_version']}));
      return {'restored': true, 'manifest': manifest, 'schema_version': version};
    } on BackupException catch (e) {
      throw EngineException(400, e.message);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }

  /// Open (or create) the on-device engine in `root`. A corrupt database is kept aside, never overwritten.
  static Future<LocalEngine> open(String root, SchemaLoader schema, {LineOcr? ocr}) async {
    Directory('$root/files').createSync(recursive: true);
    final path = '$root/uata.sqlite3';
    final notices = <Map<String, dynamic>>[];
    if (File(path).existsSync()) {
      LocalDb? probe;
      var ok = false;
      try {
        probe = await LocalDb.open(path, schema);
        ok = probe.integrityOk();
      } catch (_) {
        ok = false;
      } finally {
        probe?.close();
      }
      if (!ok) {
        final kept = '$path.corrupt-${DateTime.now().toUtc().millisecondsSinceEpoch}';
        File(path).renameSync(kept);
        for (final s in ['-wal', '-shm']) {
          if (File('$path$s').existsSync()) File('$path$s').renameSync('$kept$s');
        }
        notices.add({'code': 'database_was_corrupt', 'kept_as': kept.split('/').last, 'advice': 'restore your latest backup'});
      }
    }
    final e = LocalEngine._(root, await LocalDb.open(path, schema), schema, ocr);
    e.notices.addAll(notices);
    return e;
  }

  Future<void> wipe({bool includeBackups = false}) async {
    control.stop(reason: 'wipe', emergency: true);
    strategies.clearCache();
    if (includeBackups && Directory(backupsDir).existsSync()) Directory(backupsDir).deleteSync(recursive: true);
    await db.recreate(schema);
    final files = Directory(filesDir);
    if (files.existsSync()) files.deleteSync(recursive: true);
    files.createSync(recursive: true);
  }

  void close() => db.close();
}

class LocalEngineApi implements EngineApi {
  LocalEngineApi(this.engine);
  final LocalEngine engine;

  static const wipeConfirmation = 'DELETE ALL MY DATA';

  Future<T> _notOnPhone<T>(String feature) =>
      Future<T>.error(EngineException(501, '$feature is not available on this device yet — use the computer app'));

  /// Run synchronously-implemented services with the same error codes as the HTTP engine.
  Future<T> _run<T>(FutureOr<T> Function() fn) async {
    try {
      return await fn();
    } on EngineException {
      rethrow;
    } on SettingsError catch (e) {
      throw EngineException(422, e.message);
    } on FormatException catch (e) {
      throw EngineException(400, e.message);
    }
  }

  static Future<Uint8List> _bytes(UploadFile f) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in f.openRead()) {
      b.add(chunk);
      if (b.length > maxImageBytes + 1) break;
    }
    return b.takeBytes();
  }

  // ------------------------------------------------------------ health
  @override
  Future<bool> health() async => true;
  @override
  Future<List<Json>> notices() async => [...engine.notices];
  @override
  Future<Json> capabilities() async => {
        'engine': 'phone', 'ocr': engine.ocr != null, 'speech_to_text_phone': engine.speech != null, 'video_screen_text_phone': engine.videoFrames != null && engine.pageOcr != null, 'ocr_languages': <String>[], 'speech_to_text': false, 'ffmpeg': false,
        'screen_capture': false, 'knowledge': true, 'videos': false, 'backups': true, 'companion': false,
      };

  @override
  Future<Json> companionStatus() => _notOnPhone('companion pairing');
  @override
  Future<Json> companionPairing() => _notOnPhone('companion pairing');
  @override
  Future<void> cancelCompanionPairing() async {}
  @override
  Future<Json> revokeCompanionDevice(int id) => _notOnPhone('companion pairing');

  // ------------------------------------------------------------ settings
  @override
  Future<Json> getSettings() => _run(engine.settings.get);
  @override
  Future<Json> patchSettings(Json patch) => _run(() => engine.settings.update(patch));
  @override
  Future<Json> resetSettings() => _run(engine.settings.reset);

  // ------------------------------------------------------------ analysis control
  @override
  Future<Json> status() => _run(engine.control.status);

  @override
  Future<Json> start({String inputMode = 'upload', String? asset}) => _run(() {
        final s = engine.settings.get();
        engine.control.start(inputMode, s['candle_timeframe_sec'] as int, asset, s['screen_capture_allowed'] as bool);
        return engine.control.status();
      });

  @override
  Future<Json> stop() => _run(() {
        engine.control.stop();
        return engine.control.status();
      });

  @override
  Future<Json> emergencyStop() => _run(() {
        engine.control.stop(reason: 'emergency_stop', emergency: true);
        engine.settings.update({'continuous_analysis': false, 'screen_capture_allowed': false});
        return engine.control.status();
      });

  @override
  Future<Json> submitChartImage(UploadFile image, {String inputMode = 'upload', bool readPrices = true}) => _run(() async {
        if (engine.control.halted) throw EngineException(409, 'emergency stop is active; start analysis again first');
        final session = engine.control.currentSession();
        final s = engine.settings.get();
        final out = await engine.charts.submit(await _bytes(image), image.name, inputMode,
            screenAllowed: s['screen_capture_allowed'] as bool, sessionId: session?['id'] as int?,
            minQuality: (s['min_data_quality_to_signal'] as num).toDouble(),
            enabled: (s['indicators'] as Map).cast<String, bool>(), readPrices: readPrices);
        engine.control.lastDecision = (out['analysis'] as Map).cast<String, dynamic>();
        return out;
      });

  @override
  Future<List<Json>> listChartInputs({int limit = 50}) => _run(() => engine.charts.list(limit: limit));
  @override
  Future<Json> captureScreen() => _notOnPhone('screen capture');
  @override
  Future<List<int>> chartAnnotated(int inputId) => _run(() => engine.charts.annotatedPng(inputId));

  // ------------------------------------------------------------ knowledge library (videos stay on the computer)
  @override
  Future<List<Json>> listSources({String? kind, String? category}) => _run(() => engine.knowledge.listSources(kind: kind, category: category));
  @override
  Future<Json> getSource(int id) => _run(() => engine.knowledge.getSource(id));
  @override
  Future<String> sourceText(int id) => _run(() => engine.knowledge.sourceText(id));
  @override
  Future<void> deleteSource(int id) => _run(() => engine.knowledge.deleteSource(id));
  @override
  Future<Json> addNote({required String title, required String content, String? category, List<String> tags = const [], String itemType = 'note'}) =>
      _run(() => engine.knowledge.addNote(title, content, category: category, tags: tags, itemType: itemType));
  @override
  Future<Json> addUrl({required String url, String? title, String? notes}) => _run(() => engine.knowledge.addUrl(url, title: title, notes: notes));
  @override
  Future<Json> uploadFile(UploadFile file, {String? title, String? category, List<String> tags = const []}) => _run(() async {
        final bytes = await _allBytes(file);
        (List<kx.Chunk>, String?)? pre;
        final lower = file.name.toLowerCase();
        if (lower.endsWith('.pdf') && bytes.length <= maxUploadBytes) {
          // a book can take seconds to read: never on the UI thread; its images are then read with OCR (on device)
          pre = engine.pageOcr == null ? await _extractPdfInBackground(bytes) : await _pdfWithOcr(bytes, engine.pageOcr!);
        } else if (const ['.mp4', '.mkv', '.mov', '.avi', '.webm'].any(lower.endsWith) && _canReadVideo &&
            bytes.length <= maxUploadBytes) {
          engine.knowledge.checkNotDuplicate(bytes); // never listen to a video that is already in the library
          pre = await _readVideo(bytes, lower.substring(lower.lastIndexOf('.')));
        }
        return engine.knowledge.addFile(file.name, bytes, title: title, category: category, tags: tags, preExtracted: pre);
      });
  bool get _canReadVideo => engine.speech != null || (engine.videoFrames != null && engine.pageOcr != null);

  /// UATA Lite: the whole speech of a video and the text written on its screen (on the device), without keeping the
  /// video in a library.
  Future<String> transcribeVideoText(UploadFile file) => _run(() async {
        if (!_canReadVideo) throw EngineException(501, 'video reading is not available on this device');
        final bytes = await _allBytes(file);
        final lower = file.name.toLowerCase();
        final dot = lower.lastIndexOf('.');
        final (chunks, error) = await _readVideo(bytes, dot < 0 ? '.mp4' : lower.substring(dot));
        if (error != null) throw EngineException(422, error);
        return chunks.map((c) => c.text).join('\n');
      });

  /// Speech and on-screen text of a video → timed pieces (speech first, then the screen text). An error only when
  /// neither gave anything: a silent video with text on screen, or a talk without slides, is read.
  Future<(List<kx.Chunk>, String?)> _readVideo(Uint8List bytes, String ext) async {
    final tmp = File('${Directory.systemTemp.path}/uata_video_${DateTime.now().microsecondsSinceEpoch}$ext');
    try {
      tmp.writeAsBytesSync(bytes, flush: true);
      final speech = <kx.Chunk>[];
      String? speechError;
      if (engine.speech != null) {
        final cues = await engine.speech!(tmp.path);
        if (cues == null) {
          speechError = 'speech recognition failed for this video';
        } else if (cues.isEmpty) {
          speechError = 'no speech found in this video';
        } else {
          speech.addAll(kx.chunksFromCues(cues));
        }
      }
      final screen = await _screenText(tmp.path);
      final all = [...speech, ...screen];
      if (all.isEmpty) return (all, speechError ?? 'no speech or on-screen text found in this video');
      return (all, null);
    } finally {
      try {
        tmp.deleteSync();
        File('${tmp.path}.wav').deleteSync();
      } catch (_) {}
    }
  }

  /// The text written on a video's screen: OCR of its still frames; the same text on consecutive frames is kept once.
  Future<List<kx.Chunk>> _screenText(String videoPath) async {
    final frames = engine.videoFrames, ocr = engine.pageOcr;
    if (frames == null || ocr == null) return const [];
    final shots = await frames(videoPath) ?? const <(int, String)>[];
    final out = <kx.Chunk>[];
    var last = '';
    for (final (ms, path) in shots) {
      final f = File(path);
      try {
        final text = (await ocr(f.readAsBytesSync(), 'jpg')).replaceAll(RegExp(r'[ \t]+'), ' ').trim();
        if (text.length >= 3 && !screenTextRepeats(last, text)) out.add(kx.Chunk(text, kx.fmtTs(ms)));
        if (text.length >= 3) last = text;
      } catch (_) {
        // an unreadable frame: skip it
      } finally {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    return out;
  }

  /// UATA Lite: the text written in a picture (a strategy card, a screenshot of notes), Arabic + English OCR.
  Future<String> imageText(UploadFile file) => _run(() async {
        final ocr = engine.pageOcr;
        if (ocr == null) throw EngineException(501, 'text reading (OCR) is not available on this device');
        final bytes = await _allBytes(file);
        final lower = file.name.toLowerCase();
        return (await ocr(bytes, lower.endsWith('.png') ? 'png' : 'jpg')).trim();
      });


  @override
  Future<Json> decideItem(int itemId, String decision) => _run(() => engine.knowledge.decideItem(itemId, decision));
  @override
  Future<List<Json>> search(String query, {bool approvedOnly = false}) => _run(() => engine.knowledge.search(query, approvedOnly: approvedOnly));
  @override
  Future<List<Json>> listReports({String? status}) => _run(() => engine.knowledge.listReports(status: status));
  @override
  Future<Json> decideReport(int reportId, String decision) => _run(() => engine.knowledge.decideReport(reportId, decision));
  @override
  Future<List<Json>> listVideos() => _notOnPhone('video learning');
  @override
  Future<Json> videoPage(int sourceId) => _notOnPhone('video learning');
  @override
  Future<Json> uploadSubtitles(int sourceId, UploadFile subtitles) => _notOnPhone('video learning');
  @override
  Future<Json> reanalyzeVideo(int sourceId) => _notOnPhone('video learning');

  // ------------------------------------------------------------ strategies & training
  @override
  Future<List<Json>> strategyCatalog() => _run(engine.strategies.catalog);
  @override
  Future<List<Json>> listStrategies() => _run(engine.strategies.list);
  @override
  Future<Json> getStrategy(int id) => _run(() => engine.strategies.get(id));
  @override
  Future<Json> createStrategy(String name, Json definition, {String description = ''}) =>
      _run(() => engine.strategies.create(name, definition, description: description));
  @override
  Future<Json> updateStrategy(int id, Json patch) => _run(() => engine.strategies.update(id, patch));
  @override
  Future<void> deleteStrategy(int id) => _run(() => engine.strategies.delete(id));
  @override
  Future<Json> backtest(int strategyId, int datasetId, {double payout = 0.85, double inSample = 0.7}) =>
      _run(() => engine.strategies.backtest(strategyId, datasetId, payout: payout, inSample: inSample));
  @override
  Future<Json> approveStrategy(int id) => _run(() => engine.strategies.approve(id));
  @override
  Future<Json> retireStrategy(int id) => _run(() => engine.strategies.retire(id));
  @override
  Future<List<Json>> compareStrategies(List<int> ids, int datasetId, {double payout = 0.85}) =>
      _run(() => engine.strategies.compare(ids, datasetId, payout: payout));
  @override
  Future<List<Json>> listDatasets() => _run(engine.strategies.listDatasets);
  @override
  Future<Json> importDataset(UploadFile csv, {String? name, String? asset}) => _run(() async {
        final text = utf8.decode(await _bytes(csv), allowMalformed: true).replaceFirst('﻿', '');
        return engine.strategies.importCsv(name ?? csv.name, text, asset: asset);
      });
  @override
  Future<Json> syntheticDataset({int rows = 3000, int timeframeSec = 30, int seed = 0}) =>
      _run(() => engine.strategies.createSynthetic(n: rows, timeframeSec: timeframeSec, seed: seed));
  @override
  Future<void> deleteDataset(int id) => _run(() => engine.strategies.deleteDataset(id));

  // ------------------------------------------------------------ signals & results
  @override
  Future<List<Json>> listSignals({int limit = 100}) => _run(() => engine.records.listSignals(limit: limit));
  @override
  Future<Json> summary() => _run(engine.records.summary);
  @override
  Future<List<Json>> listResults({String? accountType}) => _run(() => engine.records.listResults(accountType: accountType));
  @override
  Future<Json> addResult(Json result) => _run(() => engine.records.addResult(result));
  @override
  Future<void> deleteResult(int id) => _run(() {
        if (!engine.records.deleteResult(id)) throw EngineException(404, 'result not found');
      });
  @override
  Future<Json> resultFromSignal(int signalId, {required String accountType, required String outcome, String? asset, String? notes}) =>
      _run(() => engine.records.resultFromSignal(signalId, accountType, outcome, asset: asset, notes: notes));
  @override
  Future<Json> dashboard(String accountType) => _run(() => engine.stats.dashboard(accountType));
  @override
  Future<List<Json>> insights(String accountType) => _run(() => engine.stats.insights(accountType));

  // ------------------------------------------------------------ backup & privacy
  @override
  Future<List<Json>> listBackups() => _run(engine.listBackups);
  @override
  Future<Json> createBackup(String passphrase) => _run(() => engine.createBackup(passphrase));
  @override
  Future<Json> restoreBackup(UploadFile file, String passphrase) =>
      _run(() async => engine.restoreBackup(await _allBytes(file), file.name, passphrase));
  @override
  Future<List<int>> backupBytes(String name) => _run(() => engine.backupFile(name).readAsBytesSync());
  @override
  Future<void> wipe({bool includeBackups = false}) => _run(() => engine.wipe(includeBackups: includeBackups));

  static Future<Uint8List> _allBytes(UploadFile f) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in f.openRead()) {
      b.add(chunk);
    }
    return b.takeBytes();
  }
}

/// PDF text plus the text inside its images (scanned pages, pictures of rules), read by the phone's OCR.
Future<(List<kx.Chunk>, String?)> _pdfWithOcr(Uint8List bytes, PageOcr ocr) async {
  final List<String> pages;
  final List<PdfPageImage> images;
  try {
    (pages, images) = await Isolate.run(() => kx.pdfParts(bytes));
  } on kx.ExtractionError catch (e) {
    return (<kx.Chunk>[], e.message);
  }
  final texts = [...pages];
  for (final img in images) {
    try {
      final t = (await ocr(img.bytes, img.ext)).trim();
      if (t.isNotEmpty) texts[img.page] = '${texts[img.page]}\n$t'.trim();
    } catch (_) {
      // an unreadable image is skipped
    }
  }
  try {
    return (kx.chunksFromPdfPages(texts, ocrTried: images.isNotEmpty), null);
  } on kx.ExtractionError catch (e) {
    return (<kx.Chunk>[], e.message);
  }
}

/// Top level so the isolate closure captures nothing but the bytes (an instance closure would drag the open database along).
Future<(List<kx.Chunk>, String?)> _extractPdfInBackground(Uint8List bytes) => Isolate.run(() {
      try {
        return (kx.extractPdf(bytes), null);
      } on kx.ExtractionError catch (e) {
        return (<kx.Chunk>[], e.message);
      }
    });


/// Strategy discovery on a stored dataset (phone engine), in a background isolate: it tries hundreds of combinations.
extension Discovery on LocalEngineApi {
  Future<Map<String, dynamic>> discoverStrategies(int datasetId, {double payout = 0.88}) async {
    final meta = engine.strategies.getDataset(datasetId);
    final path = '${engine.filesDir}/${meta['stored_path']}';
    final tf = meta['timeframe_sec'] as int;
    final report = await Isolate.run(() {
      final d = ds.parseCsv(File(path).readAsStringSync());
      return disc.discover(FeatureSet(d.open, d.high, d.low, d.close, v: d.volume), tf, payout: payout);
    });
    return {...report, 'dataset': {'id': datasetId, 'name': meta['name'], 'timeframe_sec': tf, 'rows': meta['rows']}};
  }
}

/// True when [next] is the same on-screen text as [prev] (OCR of the same slide varies a little): 80% of its words
/// were already there.
bool screenTextRepeats(String prev, String next) {
  if (prev.isEmpty) return false;
  if (prev == next) return true;
  final a = prev.toLowerCase().split(RegExp(r'\s+')).toSet();
  final b = next.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (b.isEmpty) return true;
  return b.where(a.contains).length >= 0.8 * b.length;
}
