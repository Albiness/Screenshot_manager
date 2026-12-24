import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/services/ocr_layout.dart';

/// Текст высотой [size]: ширина примерно как у настоящего шрифта.
TextFragment at(double x, double y, String text, {double size = 20}) =>
    TextFragment(text, x, y, text.length * size * 0.5, size);

void main() {
  // Каждая раскладка проверяется в разных масштабах: допуски не в пикселях.
  void check(String name, List<TextFragment> source, List<String> expected) {
    for (final scale in <double>[0.5, 1, 3]) {
      test('$name, масштаб $scale', () {
        final scaled = <TextFragment>[
          for (final f in source)
            TextFragment(f.text, f.left * scale, f.top * scale,
                f.width * scale, f.height * scale),
        ];
        expect(layoutText(scaled).split('\n'), expected);
        // Порядок, в котором куски вернул OCR, не важен.
        expect(layoutText(scaled.reversed).split('\n'), expected);
      });
    }
  }

  check('номера отдельным столбиком', <TextFragment>[
    for (var i = 1; i <= 10; i++) at(30, i * 36, '$i.'),
    for (var i = 1; i <= 10; i++) at(90, i * 36, 'Пункт номер $i'),
  ], <String>[for (var i = 1; i <= 10; i++) '$i. Пункт номер $i']);

  check('маркеры, буквы, вложенные номера', <TextFragment>[
    const TextFragment('•', 30, 27, 6, 6), at(60, 20, 'первый'),
    const TextFragment('-', 30, 66, 8, 3), at(60, 56, 'second'),
    at(30, 92, 'а)'), at(90, 92, 'третий'),
    at(30, 128, '2.1.'), at(110, 128, 'fourth'),
    at(30, 164, 'З.'), at(90, 164, 'пятый'),
  ], <String>['• первый', '- second', 'а) третий', '2.1. fourth', 'З. пятый']);

  check('номер, прочитанный как одна буква', <TextFragment>[
    at(30, 20, '5.'), at(80, 20, 'пятый'),
    at(30, 56, 'б'), at(80, 56, 'шестой'),
    at(30, 92, '7.'), at(80, 92, 'седьмой'),
  ], <String>['5. пятый', 'б шестой', '7. седьмой']);

  check('перенос пункта остаётся отдельной строкой', <TextFragment>[
    at(30, 20, '1.'), at(80, 20, 'Длинный пункт, который'),
    at(80, 56, 'не поместился'),
    at(30, 92, '2.'), at(80, 92, 'Короткий'),
  ], <String>['1. Длинный пункт, который', 'не поместился', '2. Короткий']);

  check('две колонки не смешиваются', <TextFragment>[
    for (var i = 0; i < 4; i++) ...<TextFragment>[
      at(30, 20 + i * 36, 'левая строка $i'),
      at(400, 24 + i * 36, 'right line $i'), // базовые линии не совпадают
    ],
  ], <String>[
    for (var i = 0; i < 4; i++) 'левая строка $i',
    for (var i = 0; i < 4; i++) 'right line $i',
  ]);

  check('списки в обеих колонках', <TextFragment>[
    for (var i = 1; i <= 3; i++) ...<TextFragment>[
      at(30, i * 36, '$i.'), at(80, i * 36, 'левый $i'),
      at(400, i * 36, '$i)'), at(450, i * 36, 'right $i'),
    ],
  ], <String>[
    '1. левый 1', '2. левый 2', '3. левый 3', //
    '1) right 1', '2) right 2', '3) right 3',
  ]);

  check('заголовок, колонки разной длины, подвал', <TextFragment>[
    at(30, 0, 'Заголовок во всю ширину страницы над двумя колонками текста'),
    at(30, 50, 'левая 1'), at(400, 50, 'right 1'),
    at(30, 86, 'левая 2'), at(400, 86, 'right 2'),
    at(400, 122, 'right 3'),
    at(30, 180, 'Подвал тоже во всю ширину страницы, ниже обеих колонок тут'),
  ], <String>[
    'Заголовок во всю ширину страницы над двумя колонками текста',
    'левая 1', 'левая 2', 'right 1', 'right 2', 'right 3', //
    'Подвал тоже во всю ширину страницы, ниже обеих колонок тут',
  ]);

  check('таблица: число в середине — не номер', <TextFragment>[
    for (var i = 0; i < 3; i++) ...<TextFragment>[
      at(30, i * 36, 'Город $i'), at(150, i * 36, '${i + 5}'),
      at(230, i * 36, 'штук'),
    ],
  ], <String>['Город 0', 'Город 1', 'Город 2', '5', '6', '7', 'штук', 'штук', 'штук']);

  check('разный размер шрифта', <TextFragment>[
    at(30, 0, 'Крупный заголовок', size: 48),
    at(30, 80, 'обычный'), at(110, 78, 'крупнее', size: 26),
    at(30, 120, 'мелкий', size: 12), at(30, 138, 'ещё мельче', size: 10),
  ], <String>['Крупный заголовок', 'обычный крупнее', 'мелкий', 'ещё мельче']);

  check('крупный текст рядом с двумя мелкими строками', <TextFragment>[
    at(30, 0, '24', size: 60),
    at(100, 2, 'декабря'), at(100, 34, 'четверг'),
  ], <String>['24 декабря', 'четверг']);

  check('широкий промежуток в единственной строке', <TextFragment>[
    at(30, 0, 'Файл Правка'), at(600, 0, 'Поиск'),
  ], <String>['Файл Правка Поиск']);

  test('пустой результат и испорченные координаты', () {
    expect(layoutText(<TextFragment>[]), '');
    expect(layoutText(const <TextFragment>[TextFragment('', 1e9, 1e9, -2e9, -2e9)]), '');
  });

  test('нули и буквы О не исправляются', () {
    expect(layoutText(<TextFragment>[at(0, 0, '0CR 100 ОО7')]), '0CR 100 ОО7');
  });

  test('переносы для буфера обмена Windows', () {
    expect(clipboardText('а\nб\r\nв'), 'а\r\nб\r\nв');
  });
}
