import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/widgets/details_panel.dart';

import 'support/home_harness.dart';

void main() {
  // Окно 900x620 — минимальный размер из main.dart. Рамка и заголовок Windows
  // отнимают место, поэтому внутри остаётся меньше.
  for (final size in const <Size>[Size(884, 581), Size(870, 575), Size(1180, 760)]) {
    testWidgets('панель деталей видна при ${size.width}x${size.height}',
        (tester) async {
      await withHome(
        tester,
        size: size,
        setUp: (home) => home.addImage('a.png'),
        body: (home) async {
          expect(find.byType(DetailsPanel), findsOneWidget);
          for (final button in <String>['Копировать', 'OCR снова', 'Удалить']) {
            expect(find.text(button).hitTestable(), findsOneWidget);
          }
        },
      );
      expect(tester.takeException(), isNull); // нет переполнения вёрстки
    });
  }
}
