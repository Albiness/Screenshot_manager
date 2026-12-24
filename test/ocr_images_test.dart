import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/services/ocr_service.dart';
import 'package:smart_screenshot_manager/services/screenshot_service.dart';

import 'support/home_harness.dart';
import 'support/text_images.dart';

const List<String> _items = <String>[
  'Рисуй в редакторе долго и сохрани снимок',
  'Нажми сочетание клавиш и скопируй текст',
  'Сними текущий монитор и все мониторы',
  'Заверши программу через диспетчер задач',
  'Сверни окно и запусти программу снова',
  'Открой снимок в другой программе',
  'Проверь поиск по тексту внутри снимка',
  'Закрой программу во время распознавания',
];

/// Настоящий Windows OCR на синтетических картинках.
void main() {
  late Directory root;
  late Map<String, File> images;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('ssm_test_layout_');
    images = await drawTextImages(root, <String, List<Label>>{
      for (final (name, size) in <(String, int)>[
        ('list_tiny', 13), ('list_small', 16), ('list', 20), ('list_big', 40),
      ])
        name: <Label>[
          for (var i = 0; i < 8; i++) ...<Label>[
            Label(size, size + i * size * 9 ~/ 5, '${i + 1}.', size),
            Label(size * 3, size + i * size * 9 ~/ 5, _items[i], size),
          ],
        ],
      'bullets': <Label>[
        for (var i = 0; i < 4; i++) ...<Label>[
          Label(30, 20 + i * 50, i.isEven ? '•' : '–', 28),
          Label(70, 20 + i * 50, _items[i], 28),
        ],
      ],
      'paragraph': const <Label>[
        Label(30, 20, 'Обычный абзац занимает несколько строк подряд,'),
        Label(30, 56, 'and the second line is written in English,'),
        Label(30, 92, 'а третья строка снова на русском языке.'),
      ],
      'columns': <Label>[
        for (var i = 0; i < 4; i++) ...<Label>[
          Label(30, 20 + i * 36, _items[i]),
          Label(640, 20 + i * 36, <String>[
            'Second column of text', 'has its own lines and', //
            'they should be read after', 'the whole left column',
          ][i]),
        ],
      ],
      'wrapped': const <Label>[
        Label(30, 20, '2.'), Label(70, 20, 'Второй пункт довольно длинный'),
        Label(70, 56, 'продолжение на новой строке'),
        Label(30, 92, '4.'), Label(70, 92, 'Четвёртый пункт короткий'),
      ],
      'sizes': const <Label>[
        Label(30, 20, 'Крупный заголовок', 48),
        Label(30, 110, 'Обычный текст под заголовком', 22),
        Label(30, 160, 'Small print below the heading', 15),
      ],
    });
  });
  tearDownAll(() => root.delete(recursive: true));

  Future<List<String>> read(String name) async {
    final result =
        await OcrService(temporaryDirectory: root).recognize(images[name]!);
    expect(result.error, isNull);
    return result.text.split('\n');
  }

  for (final name in <String>['list_small', 'list', 'list_big']) {
    test('нумерованный список: $name', () async {
      final lines = await read(name);
      expect(lines, hasLength(8), reason: lines.join('\n'));
      for (var i = 0; i < 8; i++) {
        final lastWord = _items[i].split(' ').last;
        expect(lines[i], endsWith(lastWord));
        // «1.» отдельно Windows иногда не видит, 3 читает как З.
        if (i != 0 && i != 2) expect(lines[i], startsWith('${i + 1}. '));
      }
    });
  }

  test('очень мелкий список: номера не отрываются от строк', () async {
    // Часть таких мелких номеров Windows не видит, а «6.» читает как «б».
    final lines = await read('list_tiny');
    expect(lines, hasLength(8), reason: lines.join('\n'));
    for (var i = 0; i < 8; i++) {
      expect(lines[i], endsWith(_items[i].split(' ').last));
    }
    expect(lines[1], startsWith('2'));
    expect(lines[7], startsWith('8'));
  });

  test('маркеры не ломают порядок строк', () async {
    final lines = await read('bullets');
    expect(lines, hasLength(4), reason: lines.join('\n'));
    for (var i = 0; i < 4; i++) {
      expect(lines[i], endsWith(_items[i].split(' ').last));
    }
  });

  test('обычный абзац на двух языках', () async {
    final lines = await read('paragraph');
    expect(lines, hasLength(3), reason: lines.join('\n'));
    expect(lines[0], startsWith('Обычный абзац'));
    expect(lines[1], contains('second'));
    expect(lines[2], startsWith('а третья строка'));
  });

  test('две колонки читаются по очереди', () async {
    final lines = await read('columns');
    expect(lines, hasLength(8), reason: lines.join('\n'));
    for (var i = 0; i < 4; i++) {
      expect(lines[i], endsWith(_items[i].split(' ').last));
    }
    expect(lines[4], startsWith('Second column'));
    expect(lines[7], startsWith('the whole'));
  });

  test('перенос пункта остаётся отдельной строкой', () async {
    final lines = await read('wrapped');
    expect(lines, hasLength(3), reason: lines.join('\n'));
    expect(lines[0], startsWith('2. Второй'));
    expect(lines[1], startsWith('продолжение'));
    expect(lines[2], startsWith('4. Четв'));
  });

  test('разный размер шрифта', () async {
    final lines = await read('sizes');
    expect(lines, hasLength(3), reason: lines.join('\n'));
    expect(lines[0], 'Крупный заголовок');
    expect(lines[1], startsWith('Обычный'));
    expect(lines[2], startsWith('Small'));
  });

  group('в приложении', () {
    late String copied;

    void captureClipboard(WidgetTester tester) {
      copied = '';
      // Настоящий буфер обмена не используется.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map<Object?, Object?>)['text']! as String;
          }
          return null;
        },
      );
    }

    Future<void> until(HomeHarness home, bool Function() done) async {
      for (var i = 0; i < 40 && !done(); i++) {
        await home.settle(2);
      }
    }

    void expectList(String text, String lineBreak) {
      final lines = text.split(lineBreak);
      expect(lines, hasLength(8), reason: text);
      expect(lines[1], startsWith('2. Нажми'));
      expect(lines[7], startsWith('8. Закрой'));
    }

    for (final button in <String>['Область', 'OCR снова']) {
      testWidgets('«$button»: переносы в базе, на экране и при копировании',
          (tester) async {
        captureClipboard(tester);
        await withHome(tester, setUp: (home) {
          home.ocr.answer = () =>
              OcrService(temporaryDirectory: root).recognize(images['list']!);
          final file = home.addImage('a.png');
          if (button == 'Область') {
            home.database.rows.clear();
            home.capture.result = CaptureResult.saved(file);
          }
        }, body: (home) async {
          await home.tap(button);
          await until(home, () => home.database.rows.first.ocrText.isNotEmpty);
          await home.settle();
          final saved = home.database.rows.single.ocrText;
          expectList(saved, '\n');

          final shown = tester
              .widgetList<SelectableText>(find.byType(SelectableText))
              .map((w) => w.textSpan?.toPlainText() ?? w.data);
          expect(shown, contains(saved));

          await tester.tap(find.byTooltip('Копировать текст'));
          await home.settle(2);
          expectList(copied, '\r\n');
        });
      });
    }

    testWidgets('режим «Текст»: переносы в буфере обмена', (tester) async {
      captureClipboard(tester);
      await withHome(tester, setUp: (home) {
        home.ocr.answer = () =>
            OcrService(temporaryDirectory: root).recognize(images['list']!);
      }, body: (home) async {
        home.capture.result = CaptureResult.saved(home.addImage('b.png'));
        home.database.rows.clear();
        await home.tap('Текст');
        await until(home, () => copied.isNotEmpty);
        expectList(copied, '\r\n');
        expect(home.database.rows, isEmpty);
      });
    });
  });
}
