import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/models/app_settings.dart';
import 'package:smart_screenshot_manager/models/screenshot_item.dart';
import 'package:smart_screenshot_manager/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory root;
  late DatabaseService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ssm_test_db_');
    service = DatabaseService(supportDirectory: () async => root);
  });
  tearDown(() async {
    await service.close();
    await root.delete(recursive: true);
  });

  ScreenshotItem item(String name, String text) => ScreenshotItem(
        filePath: 'C:\\shots\\$name',
        fileName: name,
        createdAt: DateTime(2026),
        ocrText: text,
        searchText: '$name\n$text'.toLowerCase(),
      );

  test('база старой версии открывается, записи сохраняются', () async {
    loadSqlite();
    final folder = Directory('${root.path}/SmartScreenshotManager/database')
      ..createSync(recursive: true);
    final old = await databaseFactoryFfi.openDatabase(
      '${folder.path}/screenshots.db',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) => db.execute(
          'CREATE TABLE screenshots (id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'file_path TEXT NOT NULL UNIQUE, file_name TEXT NOT NULL, '
          "created_at INTEGER NOT NULL, ocr_text TEXT NOT NULL DEFAULT '', "
          "search_text TEXT NOT NULL DEFAULT '', "
          'favorite INTEGER NOT NULL DEFAULT 0)',
        ),
      ),
    );
    await old.insert('screenshots', item('a.png', 'Счёт 2024').toMap());
    await old.close();

    expect((await service.getScreenshots()).single.ocrText, 'Счёт 2024');
    await service.saveSettings(const AppSettings(delaySeconds: 5));
    await service.close();
    expect((await service.loadSettings()).delaySeconds, 5);
  });

  test('поиск: кириллица, несколько слов, спецсимволы', () async {
    await service.insertScreenshot(item('a.png', 'Счёт 2024, скидка 100%'));
    await service.insertScreenshot(item('b.png', 'Счёт 2025, скидка 1000'));
    Future<int> found(String text) async =>
        (await service.getScreenshots(search: text)).length;
    expect(await found('СЧЁТ'), 2);
    expect(await found('2024 счёт'), 1);
    expect(await found('100%'), 1);
    expect(await found('a_png'), 0);
  });

  test('фраза, разбитая переносом, находится, переносы сохраняются', () async {
    final id = await service.insertScreenshot(item('a.png', ''));
    await service.insertScreenshot(item('b.png', 'сохрани другое'));
    const text = '1. Нарисуй и сохрани\nснимок с экрана\n2. Second item';
    await service.updateOcr(id: id, fileName: 'a.png', ocrText: text);
    for (final query in <String>[
      'сохрани снимок', 'сохрани снимок с экрана', 'экрана 2. second', //
    ]) {
      expect((await service.getScreenshots(search: query)).single.id, id,
          reason: query);
    }
    expect((await service.getScreenshots(search: 'сохрани')).length, 2);
    final saved = (await service.getScreenshots(search: 'снимок')).single;
    expect(saved.ocrText, text);
  });

  test('без библиотеки рядом с программой используется запасной путь', () {
    expect(loadSqlite(executable: '${root.path}\\app.exe'), isNull);
  });
}
