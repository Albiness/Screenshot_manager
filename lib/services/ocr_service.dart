import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:platform_ocr/platform_ocr.dart';

class OcrReadResult {
  const OcrReadResult({required this.text, this.error});

  final String text;
  final String? error;

  bool get succeeded => error == null;
}

class OcrService {
  /// [recognizer] выполняется в отдельном изоляте; подменяется в тестах.
  OcrService({
    Future<String> Function(String path) recognizer = _recognizeFile,
    Duration timeout = const Duration(seconds: 45),
  })  : _recognizer = recognizer,
        _timeout = timeout;

  final Future<String> Function(String path) _recognizer;
  final Duration _timeout;

  /// Распознаёт текст. И подготовка картинки, и сам вызов Windows OCR
  /// (он синхронный) идут в отдельном изоляте, поэтому интерфейс не замирает,
  /// а ограничение по времени действительно срабатывает.
  Future<OcrReadResult> recognize(File imageFile) async {
    try {
      final text =
          await _inIsolate(_recognizer, imageFile.path).timeout(_timeout);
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
    Future<String> Function(String path) recognizer,
    String path,
  ) {
    return Isolate.run(() => recognizer(path));
  }
}

Future<String> _recognizeFile(String path) async {
  final preparedPath = _prepareImageForOcr(path);
  final ocr = PlatformOcr();
  try {
    final result =
        await ocr.recognizeText(OcrSource.file(File(preparedPath ?? path)));
    return result.text;
  } finally {
    ocr.dispose();
    if (preparedPath != null) {
      try {
        File(preparedPath).deleteSync();
      } catch (_) {}
    }
  }
}

/// Windows OCR плохо работает с огромными (>2600 px) и с очень маленькими
/// картинками. Большие уменьшаем, маленькие увеличиваем.
/// Возвращает путь к временному файлу или null, если исходник годится как есть.
String? _prepareImageForOcr(String path) {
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

  final out = File(
    p.join(
      Directory.systemTemp.path,
      'ssm_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
    ),
  );
  out.writeAsBytesSync(img.encodePng(resized));
  return out.path;
}
