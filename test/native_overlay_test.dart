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

  group('панель инструментов', () {
    // Экран, масштаб, выделение -> проверка всех кнопок.
    Future<String> check(int w, int h, num scale, String selection) {
      return native.run('''
\$form = New-Overlay $w $h
Set-Field \$form '_s' ([single]$scale)
Set-Field \$form '_font' (New-Object Drawing.Font 'Segoe UI', ([single](12 * $scale)), ([Drawing.FontStyle]::Regular), ([Drawing.GraphicsUnit]::Pixel))
Call \$form 'BuildButtons' @()
Set-Field \$form '_hasSel' \$true
\$sel = New-Object Drawing.Rectangle $selection
Set-Field \$form '_sel' \$sel
Call \$form 'PlaceToolbar' @()
\$bar = Get-Field \$form '_tbRect'
\$screen = New-Object Drawing.Rectangle 0, 0, $w, $h
if (\$form.ClientSize.Width -ne $w) { "client=\$(\$form.ClientSize)" }
if (-not \$screen.Contains(\$bar)) { "bar outside: \$bar" }
if (\$bar.IntersectsWith(\$sel)) { 'covers selection' }
\$rects = @()
foreach (\$b in (Get-Field \$form '_btns')) {
  \$type = \$b.GetType()
  \$kind = \$type.GetField('Kind').GetValue(\$b)
  if (\$kind -eq 'sep') { continue }
  \$r = \$type.GetField('R').GetValue(\$b)
  if (-not \$bar.Contains(\$r)) { "button outside: \$kind \$r" }
  foreach (\$o in \$rects) { if (\$o.IntersectsWith(\$r)) { "overlap: \$kind" } }
  \$rects += \$r
  \$mid = New-Object Drawing.Point (\$r.X + \$r.Width / 2), (\$r.Y + \$r.Height / 2)
  \$hit = Call \$form 'HitBtn' @(\$mid)
  if (\$null -eq \$hit -or \$type.GetField('R').GetValue(\$hit) -ne \$r) { "not clickable: \$kind" }
}
"rows=\$(@(\$rects | ForEach-Object { \$_.Y } | Sort-Object -Unique).Count)"
''');
    }

    test('1280x720 при 150%: все кнопки на экране', () async {
      expect(await check(1280, 720, 1.5, '100, 100, 400, 300'), 'rows=2');
      // Снизу места нет: панель уходит вверх и не закрывает выделение.
      expect(await check(1280, 720, 1.5, '800, 300, 470, 410'), 'rows=2');
    });

    test('1920x1080 при 200%: все кнопки на экране', () async {
      expect(await check(1920, 1080, 2, '100, 100, 400, 300'), 'rows=2');
      expect(await check(1920, 1080, 2, '1200, 500, 700, 570'), 'rows=2');
    });

    test('где места хватает, остаётся одна строка', () async {
      for (final (w, h, scale) in <(int, int, num)>[
        (1366, 768, 1), (1366, 768, 1.25), (1920, 1080, 1.25), (1920, 1080, 1.5), //
      ]) {
        expect(await check(w, h, scale, '100, 100, 400, 300'), 'rows=1');
      }
    });

    test('выделение почти во весь экран: углы и низ остаются доступны',
        () async {
      for (final (w, h, scale) in <(int, int, num)>[
        (1280, 720, 1.5), (1920, 1080, 2), //
      ]) {
        final output = await native.run('''
\$form = New-Overlay $w $h
Set-Field \$form '_s' ([single]$scale)
Set-Field \$form '_font' (New-Object Drawing.Font 'Segoe UI', ([single](12 * $scale)), ([Drawing.FontStyle]::Regular), ([Drawing.GraphicsUnit]::Pixel))
Call \$form 'BuildButtons' @()
Drag \$form 0 0 $w $h
Call \$form 'PlaceToolbar' @()
\$bar = Get-Field \$form '_tbRect'
foreach (\$p in (Call \$form 'HandlePoints' @())) { if (\$bar.Contains(\$p)) { "handle covered: \$p" } }
# Resizing by the bottom right corner still works.
Drag \$form ($w - 1) ($h - 1) ($w - 200) ($h - 150)
\$size = (Get-Field \$form '_sel').Size; "\$(\$size.Width)x\$(\$size.Height)"
''');
        expect(output, '${w - 200}x${h - 150}');
      }
    });
  });

  test('об отказе буфера обмена сообщается, снимок при этом сохранён',
      () async {
    // Настоящий буфер обмена не используется: запись подменена.
    final output = await native.run(r'''
$image = New-Image 40 30
$script:calls = 0
[Ssm.Clip]::Writer = [Action[Drawing.Image]] { param($i) $script:calls++; throw 'busy' }
[Ssm.Capture]::Deliver($image, "$env:SSM_ROOT\a.png", $true)
"calls=$script:calls saved=$(Test-Path "$env:SSM_ROOT\a.png")"
[Ssm.Clip]::Writer = [Action[Drawing.Image]] { param($i) $script:calls++ }
[Ssm.Capture]::Deliver($image, "$env:SSM_ROOT\b.png", $true)
$script:calls = 0
[Ssm.Capture]::Deliver($image, "$env:SSM_ROOT\c.png", $false)
"calls=$script:calls"
''');
    expect(output.split(RegExp(r'\r?\n')), <String>[
      'ok:copy-failed', 'calls=8 saved=True', 'ok:copied', 'ok', 'calls=0', //
    ]);
  });

  test('незаконченный штрих сохраняется по Enter', () async {
    final output = await native.run(r'''
foreach ($tool in 'Line', 'Pen', 'Rect') {
  $form = New-Overlay 800 600
  Drag $form 100 100 400 400
  Set-Tool $form $tool
  Call $form 'OnMouseDown' @((Mouse 150 150))
  Call $form 'OnMouseMove' @((Mouse 350 350))
  Call $form 'OnKeyDown' @((New-Object Windows.Forms.KeyEventArgs ([Windows.Forms.Keys]::Enter)))
  $pixel = $form.ResultBitmap.GetPixel(50, 50)
  "$tool $($pixel.G -lt 200)"
}
''');
    expect(output.split(RegExp(r'\r?\n')), <String>[
      'Line True', 'Pen True', 'Rect True', //
    ]);
  });

  test('ошибка записи объясняет причину', () async {
    final output = await native.run(r'''
$image = New-Image 40 30
function Try-Save($path) {
  try { [Ssm.Capture]::Deliver($image, $path, $false) } catch { $_.Exception.GetBaseException().Message }
}
Try-Save "$env:SSM_ROOT\missing\a.png"
# Права меняются только у собственной временной папки теста.
$denied = (New-Item -ItemType Directory "$env:SSM_ROOT\denied").FullName
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
[void](icacls $denied /deny "${me}:(WD)")
Try-Save "$denied\a.png"
[void](icacls $denied /remove:d $me)
foreach ($code in 0x80070070, 0x80070027) {
  [Ssm.Output]::Explain((New-Object IO.IOException 'x', ([int]$code)), 'C:\shots\a.png')
}
''');
    final lines = output.split(RegExp(r'\r?\n'));
    expect(lines[0], contains('Папка для снимков недоступна'));
    expect(lines[1], contains('Нет прав на запись'));
    expect(lines[2], contains('Недостаточно места на диске'));
    expect(lines[3], contains('Недостаточно места на диске'));
    expect(output, isNot(contains('GDI+')));
  });

  test('процесс съёмки пишет в файл, который приложение держит открытым',
      () async {
    final file = File('${native.root.path}\\held.png')..createSync();
    final handle = await file.open();
    try {
      final output = await native.run(
        r'[Ssm.Capture]::Deliver((New-Image 40 30), "$env:SSM_ROOT\held.png", $false)',
      );
      expect(output, 'ok');
      expect(file.lengthSync(), greaterThan(50));
      expect(file.deleteSync, throwsA(isA<FileSystemException>()));
    } finally {
      await handle.close();
    }
  });

  test('неудачная запись не оставляет обрезанный файл', () async {
    final output = await native.run(r'''
$path = "$env:SSM_ROOT\partial.png"
$full = [Action[IO.Stream]] { param($s) $s.Write((New-Object byte[] 100), 0, 100); throw (New-Object IO.IOException 'x', ([int]0x80070070)) }
try { [Ssm.Output]::Write($path, $full) } catch { $_.Exception.GetBaseException().Message }
Test-Path $path
''');
    expect(output, contains('Недостаточно места на диске'));
    expect(output, endsWith('False'));
  });

  test('второй монитор слева и сверху: область вырезается без сдвига',
      () async {
    // Имитация: у такого монитора отрицательные координаты.
    final output = await native.run(r'''
$image = New-Image 800 600
$image.SetPixel(120, 130, [Drawing.Color]::Red)
$form = New-Object Ssm.OverlayForm $image, (New-Object Drawing.Rectangle -1920, -300, 800, 600), $false
[void]$form.Handle
"$($form.Left),$($form.Top)"
Drag $form 100 100 300 250
Call $form 'Finish' @($false)
$result = $form.ResultBitmap
"$($result.Width)x$($result.Height) $($result.GetPixel(20, 30).Name)"
''');
    expect(output.split(RegExp(r'\r?\n')), <String>[
      '-1920,-300', '200x150 ffff0000', //
    ]);
  });

  test('Esc отменяет выделение', () async {
    final output = await native.run(r'''
$form = New-Overlay 800 600
Drag $form 100 100 400 400
Call $form 'OnKeyDown' @((New-Object Windows.Forms.KeyEventArgs ([Windows.Forms.Keys]::Escape)))
"$($null -eq $form.ResultBitmap) $($form.IsDisposed)"
''');
    expect(output, startsWith('True'));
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
