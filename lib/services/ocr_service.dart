import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:platform_ocr/platform_ocr.dart';

import 'ocr_layout.dart';
import 'temporary_images.dart';

class OcrReadResult {
  const OcrReadResult({required this.text, this.error});

  final String text;
  final String? error;

  bool get succeeded => error == null;
}

class OcrService {
  /// [recognizer] выполняется в отдельном изоляте; подменяется в тестах.
  /// [temporaryDirectory] тоже: по умолчанию это %TEMP%.
  OcrService({
    Future<String> Function(String path, String temporaryDirectory) recognizer =
        _recognizeFile,
    Duration timeout = const Duration(seconds: 45),
    Directory? temporaryDirectory,
  })  : _recognizer = recognizer,
        _timeout = timeout,
        _temporary = temporaryDirectory ?? Directory.systemTemp;

  final Future<String> Function(String path, String temporaryDirectory)
      _recognizer;
  final Duration _timeout;
  final Directory _temporary;

  static final RegExp _temporaryName = RegExp(r'^ssm_ocr_\d+\.png$');

  /// Удаляет картинки, оставшиеся, если приложение закрыли во время OCR.
  ///
  /// Файл, который сейчас распознаётся, держит открытым [withTemporaryImage],
  /// поэтому Windows не даст его удалить.
  Future<void> removeLeftovers() =>
      removeLeftoverImages(_temporary, _temporaryName);

  /// Распознаёт текст. И подготовка картинки, и сам вызов Windows OCR
  /// (он синхронный) идут в отдельном изоляте, поэтому интерфейс не замирает,
  /// а ограничение по времени действительно срабатывает.
  Future<OcrReadResult> recognize(File imageFile) async {
    try {
      final text = await _inIsolate(
        _recognizer,
        imageFile.path,
        _temporary.path,
      ).timeout(_timeout);
      return OcrReadResult(text: text.trim());
    } on TimeoutException {
      return const OcrReadResult(
        text: '',
        error: 'превышено время распознавания',
      );
    } catch (error) {
      return OcrReadResult(text: '', error: error.toString());
    }
  }

  // Статический метод: замыкание не должно захватить сам сервис.
  static Future<String> _inIsolate(
    Future<String> Function(String path, String temporaryDirectory) recognizer,
    String path,
    String temporaryDirectory,
  ) {
    return Isolate.run(() => recognizer(path, temporaryDirectory));
  }
}

Future<String> _recognizeFile(String path, String temporaryDirectory) async {
  final prepared = _prepareImageForOcr(path);
  if (prepared == null) return _recognizeImage(File(path));
  return withTemporaryImage(temporaryDirectory, prepared, _recognizeImage);
}

Future<String> _recognizeImage(File file) async {
  final ocr = PlatformOcr();
  try {
    final result = await ocr.recognizeText(OcrSource.file(file));
    // result.text не подходит: Windows склеивает в нём строки пробелами и
    // ставит столбик номеров списка перед всем текстом.
    return layoutText(<TextFragment>[
      for (final line in result.lines)
        TextFragment(
          line.text,
          line.boundingBox.left,
          line.boundingBox.top,
          line.boundingBox.width,
          line.boundingBox.height,
        ),
    ]);
  } finally {
    ocr.dispose();
  }
}

/// Записывает [bytes] во временный файл, передаёт его в [use] и удаляет при
/// любом исходе, в том числе если не удалась сама запись.
///
/// Файл всё это время открыт: Windows не даёт удалить открытый файл, и
/// [OcrService.removeLeftovers] его не заденет. После сбоя процесса
/// блокировка исчезает сама.
@visibleForTesting
Future<T> withTemporaryImage<T>(
  String directory,
  List<int> bytes,
  Future<T> Function(File file) use,
) async {
  final file = File(
    p.join(directory, 'ssm_ocr_${DateTime.now().microsecondsSinceEpoch}.png'),
  );
  final handle = file.openSync(mode: FileMode.write);
  try {
    handle
      ..writeFromSync(bytes)
      ..flushSync();
    return await use(file);
  } finally {
    try {
      handle.closeSync();
      file.deleteSync();
    } on FileSystemException catch (_) {}
  }
}

/// Windows OCR плохо работает с огромными (>2600 px) и с очень маленькими
/// картинками. Большие уменьшаем, маленькие увеличиваем.
/// Возвращает новый PNG или null, если исходник годится как есть.
Uint8List? _prepareImageForOcr(String path) {
  final image = img.decodeImage(File(path).readAsBytesSync());
  if (image == null) return null;

  final longest = math.max(image.width, image.height);
  double scale = 1;
  if (longest > 2500) {
    scale = 2500 / longest;
  } else if (longest < 900) {
    scale = 2;
  }
  if (scale == 1) return null;

  final resized = img.copyResize(
    image,
    width: math.max(1, (image.width * scale).round()),
    height: math.max(1, (image.height * scale).round()),
    interpolation: scale > 1 ? img.Interpolation.cubic : img.Interpolation.average,
  );

  return img.encodePng(resized);
}
