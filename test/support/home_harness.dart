import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import 'package:smart_screenshot_manager/models/app_settings.dart';
import 'package:smart_screenshot_manager/models/screenshot_item.dart';
import 'package:smart_screenshot_manager/screens/home_screen.dart';
import 'package:smart_screenshot_manager/services/database_service.dart';
import 'package:smart_screenshot_manager/services/hotkey_service.dart';
import 'package:smart_screenshot_manager/services/ocr_service.dart';
import 'package:smart_screenshot_manager/services/screenshot_service.dart';

/// База в памяти.
class FakeDatabase extends DatabaseService {
  final List<ScreenshotItem> rows = <ScreenshotItem>[];
  AppSettings settings = const AppSettings();
  int insertFailures = 0;
  int insertAttempts = 0;
  bool closed = false;
  bool usedAfterClose = false;

  void _touch() => usedAfterClose = usedAfterClose || closed;

  @override
  Future<AppSettings> loadSettings() async => settings;

  @override
  Future<int> insertScreenshot(ScreenshotItem item) async {
    _touch();
    insertAttempts++;
    if (insertFailures > 0) {
      insertFailures--;
      throw StateError('database is locked');
    }
    final id = rows.length + 1;
    rows.insert(0, item.copyWith(id: id));
    return id;
  }

  @override
  Future<List<ScreenshotItem>> getScreenshots({
    String search = '',
    bool favoritesOnly = false,
  }) async =>
      List<ScreenshotItem>.of(rows);

  @override
  Future<void> updateOcr({
    required int id,
    required String fileName,
    required String ocrText,
  }) async {
    _touch();
    final index = rows.indexWhere((row) => row.id == id);
    if (index >= 0) rows[index] = rows[index].copyWith(ocrText: ocrText);
  }

  @override
  Future<void> deleteScreenshot(int id) async =>
      rows.removeWhere((row) => row.id == id);

  @override
  Future<void> close() async => closed = true;
}

class FakeCapture extends ScreenshotService {
  CaptureResult result = const CaptureResult.cancelled();
  int cleanups = 0;

  @override
  Future<void> removeLeftovers() async => cleanups++;

  @override
  Future<void> warmUp() async {}

  @override
  Future<CaptureResult> capture(
    CaptureMode mode, {
    bool copyToClipboard = false,
    int delaySeconds = 0,
  }) async =>
      result;
}

class FakeOcr extends OcrService {
  Future<OcrReadResult> Function() answer =
      () async => const OcrReadResult(text: 'распознано');
  int cleanups = 0;

  @override
  Future<void> removeLeftovers() async => cleanups++;

  @override
  Future<OcrReadResult> recognize(File imageFile) => answer();
}

class FakeHotkeys extends HotkeyService {
  List<String> errors = <String>[];

  @override
  Future<List<String>> register({
    required Future<void> Function() onRegion,
    required Future<void> Function() onText,
  }) async =>
      errors;

  @override
  Future<void> dispose() async {}
}

class HomeHarness {
  HomeHarness(this.tester);

  final WidgetTester tester;
  final Directory root = Directory.systemTemp.createTempSync('ssm_test_home_');
  final FakeDatabase database = FakeDatabase();
  final FakeCapture capture = FakeCapture();
  final FakeOcr ocr = FakeOcr();
  final FakeHotkeys hotkeys = FakeHotkeys();
  OpenResult openResult = OpenResult(type: ResultType.done, message: 'done');

  File addImage(String name) {
    final file = File(p.join(root.path, name))
      ..writeAsBytesSync(img.encodePng(img.Image(width: 40, height: 30)));
    database.rows.add(
      ScreenshotItem(
        id: database.rows.length + 1,
        filePath: file.path,
        fileName: name,
        createdAt: DateTime(2026),
        ocrText: '',
        searchText: name,
      ),
    );
    return file;
  }

  Widget get app => MaterialApp(
        home: HomeScreen(
          databaseService: database,
          screenshotService: capture,
          ocrService: ocr,
          hotkeyService: hotkeys,
          openFile: (path) async => openResult,
        ),
      );

  /// Даёт завершиться настоящему файловому вводу-выводу и анимациям.
  Future<void> settle([int steps = 8]) async {
    for (var i = 0; i < steps; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(String text) async {
    await tester.tap(find.text(text).last);
    await settle();
  }
}

/// Запускает главный экран в окне [size] со шрифтом Windows и настоящим
/// временем (нужно для работы с файлами).
Future<void> withHome(
  WidgetTester tester, {
  Size size = const Size(1180, 760),
  void Function(HomeHarness home)? setUp,
  required Future<void> Function(HomeHarness home) body,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final home = HomeHarness(tester);
  try {
    await tester.runAsync(() async {
      final font = File(r'C:\Windows\Fonts\segoeui.ttf');
      if (font.existsSync()) {
        final loader = FontLoader('Segoe UI')
          ..addFont(font.readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
      setUp?.call(home);
      await tester.pumpWidget(home.app);
      await home.settle();
      await body(home);
      await tester.pumpWidget(const SizedBox());
      await home.settle(2);
    });
  } finally {
    debugDefaultTargetPlatformOverride = null;
    try {
      home.root.deleteSync(recursive: true);
    } catch (_) {}
  }
}
