import 'dart:convert';
import 'dart:io';

/// Строка на синтетической картинке.
class Label {
  const Label(this.x, this.y, this.text, [this.size = 20]);

  final int x;
  final int y;
  final String text;
  final int size;
}

/// Рисует картинки шрифтом Windows: встроенные шрифты пакета image не знают
/// кириллицы. Возвращает файлы с теми же именами.
Future<Map<String, File>> drawTextImages(
  Directory folder,
  Map<String, List<Label>> images,
) async {
  final script = StringBuffer(r'''
$ErrorActionPreference = 'Stop'
trap { [Console]::Error.WriteLine($_); exit 1 }
Add-Type -AssemblyName System.Drawing
function Start-Image($w, $h) {
  $script:bmp = New-Object Drawing.Bitmap $w, $h
  $script:g = [Drawing.Graphics]::FromImage($script:bmp)
  $script:g.Clear([Drawing.Color]::White)
  $script:g.TextRenderingHint = 'AntiAliasGridFit'
}
function Add-Label($x, $y, $size, $base64) {
  $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($base64))
  $font = New-Object Drawing.Font 'Segoe UI', ([single]$size), ([Drawing.FontStyle]::Regular), ([Drawing.GraphicsUnit]::Pixel)
  $script:g.DrawString($text, $font, [Drawing.Brushes]::Black, [single]$x, [single]$y)
}
''');
  images.forEach((name, labels) {
    final bottom = labels
        .map((l) => l.y + l.size * 2)
        .reduce((a, b) => a > b ? a : b);
    script.writeln('Start-Image 1100 ${bottom + 20}');
    for (final l in labels) {
      final text = base64.encode(utf8.encode(l.text));
      script.writeln("Add-Label ${l.x} ${l.y} ${l.size} '$text'");
    }
    script.writeln("\$script:bmp.Save(\"\$env:SSM_OUT\\$name.png\")");
  });
  final file = File('${folder.path}\\draw.ps1')
    ..writeAsStringSync(script.toString());
  final result = await Process.run(
    'powershell.exe',
    <String>['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', file.path],
    environment: <String, String>{'SSM_OUT': folder.path},
  );
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  return <String, File>{
    for (final name in images.keys) name: File('${folder.path}\\$name.png'),
  };
}
