import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/services/screenshot_service.dart';

import 'support/fake_process.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ssm_test_service_');
    // Окно «свёрнуто», поэтому сервис его не прячет.
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => true,
    );
  });
  tearDown(() => root.delete(recursive: true));

  ScreenshotService service(
    Future<void> Function(FakeProcess process, Map<String, String> env) script, {
    Duration timeout = const Duration(milliseconds: 300),
    void Function(FakeProcess process)? onStart,
  }) {
    return ScreenshotService(
      processTimeout: timeout,
      documentsDirectory: () async => root,
      temporaryDirectory: () async => root,
      supportDirectory: () async => root,
      startProcess: (executable, arguments, environment) async {
        final process = FakeProcess();
        onStart?.call(process);
        unawaited(script(process, environment));
        return process;
      },
    );
  }

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  void succeed(FakeProcess process, Map<String, String> env, [String result = 'ok']) {
    File(env['SSM_OUT']!).writeAsBytesSync(<int>[1, 2, 3]);
    File(env['SSM_RESULT']!).writeAsStringSync(result);
    process.finish();
  }

  group('ограничение времени', () {
    test('работа в редакторе не ограничена', () async {
      final result = await service((process, env) async {
        process.line('ssm:overlay-open');
        await wait(900); // втрое дольше ограничения
        process.line('ssm:overlay-closed');
        await wait(50);
        succeed(process, env);
      }).capture(CaptureMode.region);
      expect(result.status, CaptureStatus.saved);
    });

    test('зависший запуск прерывается', () async {
      late FakeProcess started;
      final result = await service(
        (process, env) async {},
        onStart: (process) => started = process,
      ).capture(CaptureMode.region);
      expect(result.status, CaptureStatus.failed);
      expect(result.error, contains('Превышено время'));
      expect(started.killed, isTrue);
    });

    test('зависшее сохранение после редактора прерывается', () async {
      final result = await service((process, env) async {
        process.line('ssm:overlay-open');
        await wait(400);
        process.line('ssm:overlay-closed');
      }).capture(CaptureMode.region);
      expect(result.status, CaptureStatus.failed);
    });

    test('процессу передаётся номер приложения', () async {
      String? parent;
      await service((process, env) async {
        parent = env['SSM_PARENT'];
        succeed(process, env);
      }).capture(CaptureMode.region);
      expect(parent, '$pid');
    });
  });

  test('результат копирования доходит до приложения', () async {
    for (final (answer, expected) in <(String, CopyStatus)>[
      ('ok', CopyStatus.notRequested),
      ('ok:copied', CopyStatus.copied),
      ('ok:copy-failed', CopyStatus.failed),
    ]) {
      final result = await service(
        (process, env) async => succeed(process, env, answer),
      ).capture(CaptureMode.region);
      expect(result.status, CaptureStatus.saved);
      expect(result.clipboard, expected);
    }
  });

  test('папку снимков нельзя создать: ошибка понятна, съёмка не начинается',
      () async {
    final notFolder = File('${root.path}/file')..writeAsStringSync('');
    var started = false;
    final result = await ScreenshotService(
      documentsDirectory: () async => Directory(notFolder.path),
      startProcess: (executable, arguments, environment) async {
        started = true;
        return FakeProcess();
      },
    ).capture(CaptureMode.screen);
    expect(result.status, CaptureStatus.failed);
    expect(result.error, contains('Не удалось открыть папку для снимков'));
    expect(started, isFalse);
  });

  group('временный снимок режима «Текст»', () {
    List<String> images() => <String>[
          for (final entity in root.listSync())
            if (entity.path.endsWith('.png')) entity.uri.pathSegments.last,
        ];

    test('занят до конца распознавания, затем удаляется', () async {
      final capture = service((process, env) async => succeed(process, env));
      final result = await capture.capture(CaptureMode.text);
      expect(images().single, matches(r'^ssm_text_\d+\.png$'));

      await capture.removeLeftovers(); // уборка не трогает используемый файл
      expect(await result.file!.readAsBytes(), <int>[1, 2, 3]);

      await capture.deleteTemporaryFile(result.file);
      expect(images(), isEmpty);
    });

    test('удаляется при отмене, ошибке, пустом файле и тайм-ауте', () async {
      for (final (answer, expected) in <(String?, CaptureStatus)>[
        ('cancel', CaptureStatus.cancelled),
        ('error:сбой', CaptureStatus.failed),
        ('ok', CaptureStatus.failed), // процесс ничего не записал
        (null, CaptureStatus.failed),
      ]) {
        final result = await service((process, env) async {
          if (answer == null) return;
          File(env['SSM_RESULT']!).writeAsStringSync(answer);
          process.finish();
        }).capture(CaptureMode.text);
        expect(result.status, expected, reason: '$answer');
        expect(images(), isEmpty, reason: '$answer');
      }
    });

    test('уборка удаляет только ssm_text_<цифры>.png', () async {
      const own = <String>['ssm_text_1.png', 'ssm_text_1798146669875261.png'];
      const foreign = <String>[
        'my_ssm_text_1.png', 'photo.png', 'ssm_ocr_1.png', 'ssm_text_1.txt', //
        'ssm_text_20261224_221530_123.png', 'ssm_text_notes.png',
      ];
      for (final name in <String>[...own, ...foreign]) {
        File('${root.path}/$name').writeAsStringSync('x');
      }
      await service((process, env) async {}).removeLeftovers();
      expect(
        root.listSync().map((e) => e.uri.pathSegments.last).toSet(),
        foreign.toSet(),
      );
    });
  });

  test('отмена выделения не оставляет файлов', () async {
    final result = await service((process, env) async {
      File(env['SSM_RESULT']!).writeAsStringSync('cancel');
      process.finish();
    }).capture(CaptureMode.region);
    expect(result.status, CaptureStatus.cancelled);
    expect(
      root.listSync(recursive: true).where((e) => e.path.endsWith('.png')),
      isEmpty,
    );
  });
}
