import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:smart_screenshot_manager/services/native_capture_script.dart';

/// Запускает настоящий C#-код съёмки из временной папки.
///
/// Экран не снимается, окна не показываются, буфер обмена не используется:
/// проверки работают только с синтетическими картинками.
class NativeHarness {
  NativeHarness._(this.root, this.paths);

  final Directory root;
  final NativeCapturePaths paths;

  static Future<NativeHarness> create() async {
    final root = await Directory.systemTemp.createTemp('ssm_test_native_');
    final paths = await NativeCapture.ensureInstalled(supportDirectory: root);
    final harness = NativeHarness._(root, paths);
    final result = await harness.runAppScript();
    if (result != 'ok') throw StateError('Компиляция оверлея: $result');
    return harness;
  }

  /// Запускает скрипт приложения в режиме warm (только компиляция).
  Future<String> runAppScript() async {
    final resultFile = File(p.join(root.path, 'result.txt'));
    if (resultFile.existsSync()) resultFile.deleteSync();
    await _powershell(paths.scriptPath, <String, String>{
      'SSM_MODE': 'warm',
      'SSM_RESULT': resultFile.path,
      'SSM_DLL': paths.dllPath,
      'SSM_PARENT': '$pid',
    });
    return resultFile.existsSync() ? resultFile.readAsStringSync() : '';
  }

  /// Выполняет [body] с загруженным оверлеем и возвращает stdout.
  Future<String> run(String body) async {
    final file = File(
      p.join(root.path, 'check_${DateTime.now().microsecondsSinceEpoch}.ps1'),
    );
    await file.writeAsBytes(
      <int>[0xEF, 0xBB, 0xBF, ...utf8.encode('$_prelude\n$body')],
    );
    final result = await _powershell(file.path, <String, String>{
      'SSM_DLL': paths.dllPath,
      'SSM_ROOT': root.path,
    });
    if (result.exitCode != 0) {
      throw StateError('PowerShell: ${result.stdout}\n${result.stderr}');
    }
    return (result.stdout as String).trim();
  }

  Future<ProcessResult> _powershell(String file, Map<String, String> env) {
    return Process.run(
      'powershell.exe',
      <String>[
        '-NoLogo', '-NoProfile', '-NonInteractive', '-STA', //
        '-ExecutionPolicy', 'Bypass', '-File', file,
      ],
      environment: env,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  }

  Future<void> dispose() async {
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  }

  static const String _prelude = r'''
$ErrorActionPreference = 'Stop'
trap { [Console]::Error.WriteLine($_.ToString() + $_.ScriptStackTrace); exit 1 }
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -Path $env:SSM_DLL
[Ssm.Native]::EnableDpiAwareness()
$Flags = [Reflection.BindingFlags]'Instance,Static,NonPublic,Public'
$Overlay = [Ssm.OverlayForm]
function Set-Field($obj, $name, $value) { $Overlay.GetField($name, $Flags).SetValue($obj, $value) }
function Get-Field($obj, $name) { $Overlay.GetField($name, $Flags).GetValue($obj) }
function Call($obj, $name, [object[]]$list) {
  $plain = New-Object object[] $list.Count
  for ($q = 0; $q -lt $list.Count; $q++) { $plain[$q] = $list[$q].psobject.BaseObject }
  $Overlay.GetMethod($name, $Flags).Invoke($obj, $plain)
}
function Mouse($x, $y) { New-Object Windows.Forms.MouseEventArgs ([Windows.Forms.MouseButtons]::Left), 1, $x, $y, 0 }
function Drag($form, $x1, $y1, $x2, $y2) {
  Call $form 'OnMouseDown' @((Mouse $x1 $y1)); Call $form 'OnMouseMove' @((Mouse $x2 $y2)); Call $form 'OnMouseUp' @((Mouse $x2 $y2))
}
function Set-Tool($form, $name) { Call $form 'SetTool' @([Enum]::Parse($Overlay.GetNestedType('Tool', $Flags), $name)) }
function New-Image($w, $h) {
  $bmp = New-Object Drawing.Bitmap $w, $h, ([Drawing.Imaging.PixelFormat]::Format24bppRgb)
  $g = [Drawing.Graphics]::FromImage($bmp); $g.Clear([Drawing.Color]::White); $g.Dispose(); $bmp
}
# The form is created but never shown.
function New-Overlay($w, $h) {
  $form = New-Object Ssm.OverlayForm (New-Image $w $h), (New-Object Drawing.Rectangle 0, 0, $w, $h), $false
  [void]$form.Handle; $form
}
''';
}
