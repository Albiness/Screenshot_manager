import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/native_harness.dart';

void main() {
  late NativeHarness native;

  setUpAll(() async => native = await NativeHarness.create());
  tearDownAll(() => native.dispose());

  test('сигнал об открытом редакторе доходит через stdout', () async {
    expect(
      await native.run("[Ssm.Signal]::Send('overlay-open')"),
      'ssm:overlay-open',
    );
  });

  test('повреждённая DLL оверлея пересобирается', () async {
    await File(native.paths.dllPath).writeAsString('broken');
    expect(await native.runAppScript(), 'ok');
    expect(await File(native.paths.dllPath).length(), greaterThan(10000));
  });

  test('процесс съёмки завершается вместе с приложением', () async {
    // Вместо приложения — процесс-пустышка, который тест сам и завершает.
    final parent = await Process.start('powershell.exe', <String>[
      '-NoProfile', '-NonInteractive', '-Command', 'Start-Sleep 60', //
    ]);
    addTearDown(parent.kill);
    final started = Completer<void>();
    final watch = Stopwatch()..start();
    final child = native.run('''
[Ssm.ParentWatch]::Start('${parent.pid}')
Set-Content "\$env:SSM_ROOT\\watching" 1
Start-Sleep 30
'survived'
''').then((_) => 'survived', onError: (Object _) => 'stopped');
    final marker = File('${native.root.path}\\watching');
    Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (marker.existsSync()) {
        timer.cancel();
        started.complete();
      }
    });
    await started.future.timeout(const Duration(seconds: 20));
    parent.kill();
    expect(await child, 'stopped');
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });
}
