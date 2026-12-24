import 'package:flutter_test/flutter_test.dart';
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
