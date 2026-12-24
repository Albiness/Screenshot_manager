import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_file/open_file.dart';
import 'package:smart_screenshot_manager/services/ocr_service.dart';
import 'package:smart_screenshot_manager/services/screenshot_service.dart';

import 'support/home_harness.dart';

void main() {
  group('сообщение после съёмки', () {
    for (final (status, text) in <(CopyStatus, String)>[
      (CopyStatus.copied, 'Скриншот сохранён и скопирован'),
      (CopyStatus.failed, 'сохранён, но не скопирован'),
      (CopyStatus.notRequested, 'Скриншот сохранён.'),
    ]) {
      testWidgets('$status', (tester) async {
        await withHome(tester, body: (home) async {
          final file = home.addImage('new.png');
          home.database.rows.clear();
          home.capture.result = CaptureResult.saved(file, clipboard: status);
          await home.tap('Область');
          expect(find.textContaining(text), findsOneWidget);
          expect(home.database.rows, hasLength(1));
        });
      });
    }
  });

  group('режим «Текст»: временный снимок удаляется', () {
    for (final (name, answer) in <(String, Future<OcrReadResult> Function())>[
      ('после распознавания', () async => const OcrReadResult(text: '')),
      ('при ошибке OCR', () async => const OcrReadResult(text: '', error: 'сбой')),
      ('при исключении', () async => throw StateError('сбой')),
    ]) {
      testWidgets(name, (tester) async {
        await withHome(tester, body: (home) async {
          final file = home.addImage('ssm_text_1.png');
          home.capture.result = CaptureResult.saved(file);
          home.ocr.answer = () {
            expect(file.existsSync(), isTrue);
            return answer();
          };
          await home.tap('Текст');
          expect(file.existsSync(), isFalse);
        });
      });
    }

    testWidgets('если окно закрыли во время распознавания', (tester) async {
      await withHome(tester, body: (home) async {
        final file = home.addImage('ssm_text_1.png');
        final answer = Completer<OcrReadResult>();
        home.capture.result = CaptureResult.saved(file);
        home.ocr.answer = () => answer.future;
        await home.tap('Текст');
        await tester.pumpWidget(const SizedBox());
        answer.complete(const OcrReadResult(text: 'поздно'));
        await home.settle();
        expect(file.existsSync(), isFalse);
      });
    });
  });

  group('база недоступна сразу после съёмки', () {
    Future<void> shoot(WidgetTester tester, int failures,
        Future<void> Function(HomeHarness home, String path) check) {
      return withHome(tester, body: (home) async {
        final file = home.addImage('new.png');
        home.database
          ..rows.clear()
          ..insertFailures = failures;
        home.capture.result = CaptureResult.saved(file);
        await home.tap('Область');
        await home.settle(30);
        await check(home, file.path);
      });
    }

    testWidgets('временный отказ: запись добавляется со второй попытки',
        (tester) async {
      await shoot(tester, 1, (home, path) async {
        expect(home.database.rows.single.filePath, path);
        expect(find.textContaining('Скриншот сохранён.'), findsOneWidget);
      });
    });

    testWidgets('постоянный отказ: сообщается, где лежит файл', (tester) async {
      await shoot(tester, 99, (home, path) async {
        expect(find.textContaining('не добавлен в список'), findsOneWidget);
        expect(find.textContaining(path), findsOneWidget);
        expect(home.root.listSync(), hasLength(1)); // снимок не потерян
      });
    });
  });

  testWidgets('«Открыть» сообщает об ошибке', (tester) async {
    await withHome(tester, setUp: (home) {
      home.addImage('a.png');
      home.openResult = OpenResult(type: ResultType.error, message: 'x');
    }, body: (home) async {
      await home.tap('Открыть');
      expect(find.textContaining('Не удалось открыть файл'), findsOneWidget);
    });
  });

  testWidgets('«OCR снова» сообщает, что файла нет', (tester) async {
    await withHome(tester, setUp: (home) => home.addImage('a.png').deleteSync(),
        body: (home) async {
      await home.tap('OCR снова');
      expect(find.text('Файл не найден.'), findsOneWidget);
    });
  });

  group('удаление', () {
    Future<void> delete(HomeHarness home) async {
      await home.tap('Удалить');
      await home.tap('Удалить');
    }

    testWidgets('обычный файл удаляется вместе с записью', (tester) async {
      await withHome(tester, setUp: (home) => home.addImage('a.png'),
          body: (home) async {
        final path = home.database.rows.single.filePath;
        await delete(home);
        expect(home.database.rows, isEmpty);
        expect(home.root.listSync().where((e) => e.path == path), isEmpty);
      });
    });

    testWidgets('занятый файл: запись остаётся, ошибка понятна',
        (tester) async {
      await withHome(tester, setUp: (home) => home.addImage('a.png'),
          body: (home) async {
        final file = home.root.listSync().single;
        final lock = home.addImage('a.png').openSync();
        home.database.rows.removeLast();
        await delete(home);
        lock.closeSync();
        expect(file.existsSync(), isTrue);
        expect(home.database.rows, hasLength(1));
        expect(find.textContaining('занят другой программой'), findsOneWidget);
        expect(find.textContaining('errno'), findsNothing);

        await delete(home); // после освобождения удаляется
        expect(file.existsSync(), isFalse);
        expect(home.database.rows, isEmpty);
      });
    });

    testWidgets('файла уже нет: запись удаляется', (tester) async {
      await withHome(tester,
          setUp: (home) => home.addImage('a.png').deleteSync(),
          body: (home) async {
        await delete(home);
        expect(home.database.rows, isEmpty);
      });
    });
  });
}
