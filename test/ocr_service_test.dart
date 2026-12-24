import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:platform_ocr/platform_ocr.dart';
import 'package:smart_screenshot_manager/services/ocr_service.dart';

import 'support/home_harness.dart';

Future<String> _fail(String path, String temp) async => throw StateError('движок недоступен');
Future<String> _hang(String path, String temp) =>
    Future<String>.delayed(const Duration(seconds: 5), () => 'поздно');

Future<String> _blockThread(String path, String temp) async {
  final watch = Stopwatch()..start();
  while (watch.elapsedMilliseconds < 600) {}
  return 'готово';
}

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('ssm_test_ocr_'));
  tearDown(() => root.delete(recursive: true));

  File picture(int width, int height) {
    final image = img.Image(width: width, height: height)
      ..clear(img.ColorRgb8(255, 255, 255));
    for (final (i, text) in <String>['Invoice 2024', 'Total amount', 'Hello world'].indexed) {
      img.drawString(image, text,
          font: img.arial48, x: 40, y: 40 + i * 90, color: img.ColorRgb8(0, 0, 0));
    }
    return File('${root.path}/$width.png')
      ..writeAsBytesSync(img.encodePng(image));
  }

  test('текст из изолята совпадает с прямым вызовом Windows OCR', () async {
    // Этот размер не масштабируется, поэтому вход обоих вызовов одинаков.
    final file = picture(1200, 500);
    final direct =
        (await PlatformOcr().recognizeText(OcrSource.file(file))).text.trim();
    final result = await OcrService().recognize(file);
    expect(result.error, isNull);
    expect(result.text, contains('2024'));
    // Слова те же и в том же порядке, но строки теперь разделены переносами.
    expect(result.text.split('\n'), hasLength(3));
    expect(result.text.replaceAll('\n', ' '), direct);
  });

  test('маленькие и большие картинки распознаются, временные файлы убраны',
      () async {
    final temp = Directory('${root.path}/temp')..createSync();
    final service = OcrService(temporaryDirectory: temp);
    for (final width in <int>[600, 3000]) {
      final result = await service.recognize(picture(width, 400));
      expect(result.text, contains('2024'), reason: 'ширина $width');
      expect(temp.listSync(), isEmpty);
    }
  });

  group('временный файл', () {
    test('удаляется после успеха и после ошибки', () async {
      late File used;
      final text = await withTemporaryImage(root.path, <int>[1, 2], (file) async {
        used = file;
        return '${file.readAsBytesSync()}';
      });
      expect(text, '[1, 2]');
      expect(used.existsSync(), isFalse);

      await expectLater(
        withTemporaryImage<void>(root.path, <int>[1], (file) async {
          used = file;
          throw StateError('сбой OCR');
        }),
        throwsStateError,
      );
      expect(used.existsSync(), isFalse);
      expect(root.listSync(), isEmpty);
    });

    test('уборка не трогает используемый файл и чужие файлы', () async {
      final service = OcrService(temporaryDirectory: root);
      File add(String name) => File('${root.path}/$name')..writeAsStringSync('x');
      final leftovers = <File>[add('ssm_ocr_1.png'), add('ssm_ocr_1798146669875261.png')];
      final foreign = <File>[
        add('ssm_ocr_1.txt'), add('ssm_ocr_notes.png'), add('my_ssm_ocr_1.png'), //
        add('ssm_text_1.png'), add('photo.png'),
      ];
      final folder = Directory('${root.path}/ssm_ocr_2.png')..createSync();

      await withTemporaryImage<void>(root.path, <int>[1, 2, 3], (file) async {
        await service.removeLeftovers();
        expect(file.readAsBytesSync(), <int>[1, 2, 3]);
      });

      expect(leftovers.where((file) => file.existsSync()), isEmpty);
      expect(foreign.where((file) => !file.existsSync()), isEmpty);
      expect(folder.existsSync(), isTrue);
    });

    test('недоступная папка не вызывает ошибку', () async {
      await OcrService(temporaryDirectory: Directory('${root.path}/no'))
          .removeLeftovers();
    });

    testWidgets('уборка выполняется один раз при старте', (tester) async {
      await withHome(tester, body: (home) async {
        expect(home.ocr.cleanups, 1);
        expect(home.capture.cleanups, 1);
      });
    });
  });

  test('ошибка распознавания возвращается из изолята', () async {
    final result = await OcrService(recognizer: _fail).recognize(File('x.png'));
    expect(result.succeeded, isFalse);
    expect(result.error, contains('движок недоступен'));

    final notImage = File('${root.path}/bad.png')..writeAsStringSync('text');
    expect((await OcrService().recognize(notImage)).succeeded, isFalse);
    expect(
      (await OcrService().recognize(File('${root.path}/no.png'))).succeeded,
      isFalse,
    );
  });

  test('зависшее распознавание прерывается по времени', () async {
    final result = await OcrService(
      recognizer: _hang,
      timeout: const Duration(milliseconds: 200),
    ).recognize(File('x.png'));
    expect(result.error, contains('превышено время'));
  });

  test('синхронная работа движка не блокирует интерфейс', () async {
    final watch = Stopwatch()..start();
    var last = 0, worst = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
      final now = watch.elapsedMilliseconds;
      worst = math.max(worst, now - last);
      last = now;
    });
    final result =
        await OcrService(recognizer: _blockThread).recognize(File('x.png'));
    timer.cancel();
    expect(result.text, 'готово');
    expect(last, greaterThan(500), reason: 'таймер работал всё это время');
    expect(worst, lessThan(300));
  });

  testWidgets('ошибка OCR видна в окне', (tester) async {
    await withHome(tester, setUp: (home) {
      home.addImage('a.png');
      home.ocr.answer =
          () async => const OcrReadResult(text: '', error: 'движок недоступен');
    }, body: (home) async {
      await home.tap('OCR снова');
      expect(find.textContaining('движок недоступен'), findsOneWidget);
    });
  });

  testWidgets('окно закрыто во время OCR: база не открывается заново',
      (tester) async {
    late FakeDatabase database;
    await withHome(tester, setUp: (home) => home.addImage('a.png'),
        body: (home) async {
      database = home.database;
      final answer = Completer<OcrReadResult>();
      home.ocr.answer = () => answer.future;
      await home.tap('OCR снова');
      await tester.pumpWidget(const SizedBox());
      answer.complete(const OcrReadResult(text: 'поздно'));
      await home.settle();
    });
    expect(tester.takeException(), isNull);
    expect(database.closed, isTrue);
    expect(database.usedAfterClose, isFalse);
  });
}
