/// UATA Lite — a separate, small app (Android flavor "lite", application id com.uata.lite):
/// the floating strip over the Pocket Option app, the video and picture readers, and ONE active strategy.
/// No training, testing, strategy search, quick start, paper / demo / automatic trading, statistics or results.
/// It never trades: it only reads the screen (with the user's permission) and opens the trading app.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:material_ui/material_ui.dart';

import 'core/engine_api.dart';
import 'core/window_controller.dart';
import 'engine/local/local_host.dart';
import 'lite/chart_clean.dart';
import 'lite/lite_alert.dart';
import 'lite/lite_controller.dart';
import 'lite/lite_early.dart';
import 'lite/lite_home.dart';
import 'lite/lite_library.dart';
import 'lite/lite_paper.dart';
import 'lite/lite_trade.dart';
import 'platform/android_overlay.dart';
import 'platform/screen_capture.dart';
import 'state/app_state.dart';
import 'state/live_mode.dart';
import 'ui/overlay/overlay_app.dart';
import 'ui/screens/crop_screen.dart';

final _navigatorKey = GlobalKey<NavigatorState>();

Stream<dynamic> _liveCommands() {
  final port = registerPort(overlayCommandPort);
  final out = StreamController<dynamic>.broadcast();
  port.listen(out.add);
  FlutterOverlayWindow.overlayListener.listen(out.add);
  return out.stream;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  final engine = await LocalEngineHost().connect(); // everything runs on the phone
  late final AppState state;
  state = AppState(
    engine: engine,
    window: await WindowController.create(),
    overlay: Platform.isAndroid ? AndroidOverlayController() : NoOverlay(),
    askCrop: (f) async {
      final ctx = _navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return CropDecision(f, null);
      return askChartCrop(ctx, state, f);
    },
  );
  await state.init();
  // Lite: signals come only from the user's active strategy, never from the built-in pattern detector
  if (state.settings['pattern_signals'] != false) {
    try {
      await state.updateSettings({'pattern_signals': false});
    } on EngineException {
      // an older engine without the setting: the Lite adjust step replaces its signal anyway
    }
  }
  final lite = LiteController(state,
      library: await LiteLibrary.load(), alert: await LiteAlert.load(), early: await LiteEarly.load(),
      paper: await LitePaper.load(),
      trade: await LiteTrade.load(fallback: state.settings['trade_duration_min_sec'] as int?));
  if (Platform.isAndroid) {
    state.live = LiveMode(
      state: state,
      screen: LiteCleanScreenSource(AndroidScreenSource()),
      now: lite.early.stripClock, // early signal: the automatic reading 3 s before the candle closes
      crop: loadLastCrop,
      commands: _liveCommands(),
      adjust: lite.adjust,
      intercept: lite.handleCommand, // Lite keeps its own trade duration (short trades allowed)
      overlayExtra: lite.overlayExtra,
      lite: true,
      onSetFrame: (png) async {
        FlutterForegroundTask.launchApp();
        final ctx = _navigatorKey.currentContext;
        if (ctx == null || !ctx.mounted) return;
        await askChartCrop(ctx, state, UploadFile(name: 'screen.png', length: png.length, openRead: () => Stream.value(png)));
      },
    );
  }
  runApp(LiteApp(state: state, lite: lite, navigatorKey: _navigatorKey));
}

/// Entry point of the Android floating window (separate Flutter engine) — the same strip as the full app, in Lite mode.
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OverlayApp(ticker: Duration(seconds: 1)));
}
