import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Удаляет из [directory] файлы с именем [name], оставшиеся от прошлых
/// запусков.
///
/// Используемые файлы программа держит открытыми, а открытый файл Windows
/// удалить не даёт, поэтому они остаются на месте. После сбоя процесса
/// блокировка исчезает сама.
Future<void> removeLeftoverImages(Directory directory, RegExp name) async {
  try {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      if (!name.hasMatch(p.basename(entity.path))) continue;
      try {
        await entity.delete();
      } on FileSystemException {
        // Используется прямо сейчас.
      }
    }
  } on FileSystemException catch (error) {
    debugPrint('Temporary images cleanup failed: $error');
  }
}
