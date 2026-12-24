import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/services/native_capture_script.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ssm_test_script_');
  });
  tearDown(() => root.delete(recursive: true));

  Future<File> install() async => File(
        (await NativeCapture.ensureInstalled(supportDirectory: root)).scriptPath,
      );

  test('повреждённый скрипт восстанавливается перед следующим запуском',
      () async {
    final script = await install();
    final original = await script.readAsBytes();

    await script.writeAsBytes(original.sublist(0, 5)); // запись оборвалась
    await install();
    expect(await script.readAsBytes(), original);

    // Та же длина, другое содержимое.
    await script.writeAsBytes(<int>[...original]..[100] ^= 1);
    await install();
    expect(await script.readAsBytes(), original);

    await script.delete();
    await install();
    expect(await script.readAsBytes(), original);
  });

  test('целый скрипт не перезаписывается, лишних файлов не остаётся', () async {
    final script = await install();
    final past = DateTime(2020);
    await script.setLastModified(past);
    await install();
    expect(await script.lastModified(), past);
    expect(script.parent.listSync(), hasLength(1));
  });

  test('если заменить файл нельзя, ошибка видна и временный файл убран',
      () async {
    final script = await install();
    await script.writeAsString('broken');
    final lock = await script.open(); // Windows не даст заменить открытый файл
    try {
      await expectLater(install(), throwsA(isA<FileSystemException>()));
      expect(script.parent.listSync(), hasLength(1));
      expect(await script.readAsString(), 'broken');
    } finally {
      await lock.close();
    }
  });
}
