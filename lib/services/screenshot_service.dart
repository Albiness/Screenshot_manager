import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'native_capture_script.dart';
import 'temporary_images.dart';

enum CaptureMode {
  /// Выделение области с редактором (перо, стрелки, мозаика, текст…).
  region,

  /// Весь монитор, на котором сейчас курсор.
  screen,

  /// Все мониторы одним снимком.
  allScreens,

  /// Выделить область и достать из неё текст (снимок не сохраняется).
  text,
}

enum CaptureStatus { saved, cancelled, failed }

/// Что стало с копированием снимка в буфер обмена.
enum CopyStatus { notRequested, copied, failed }

class CaptureResult {
  const CaptureResult._(
    this.status, {
    this.file,
    this.error,
    this.clipboard = CopyStatus.notRequested,
  });

  const CaptureResult.saved(
    File file, {
    CopyStatus clipboard = CopyStatus.notRequested,
  }) : this._(CaptureStatus.saved, file: file, clipboard: clipboard);
  const CaptureResult.cancelled() : this._(CaptureStatus.cancelled);
  const CaptureResult.failed(String error)
      : this._(CaptureStatus.failed, error: error);

  final CaptureStatus status;
  final File? file;
  final String? error;
  final CopyStatus clipboard;
}

class _NativeResult {
  const _NativeResult(
    this.status, [
    this.detail,
    this.clipboard = CopyStatus.notRequested,
  ]);

  final String status; // ok | cancel | error
  final String? detail;
  final CopyStatus clipboard;

  bool get ok => status == 'ok';
  bool get cancelled => status == 'cancel';
}

typedef NativeProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments,
  Map<String, String> environment,
);

Future<Process> _startProcess(
  String executable,
  List<String> arguments,
  Map<String, String> environment,
) {
  return Process.start(
    executable,
    arguments,
    environment: environment,
    includeParentEnvironment: true,
    runInShell: false,
  );
}

/// Захват экрана на Windows. Снимок и выбор области делает отдельный процесс
/// (см. native_capture_script.dart), а Flutter-окно только прячется на время
/// съёмки — никаких fullscreen-переключений и тяжёлой работы с PNG в UI.
class ScreenshotService {
  /// Параметры нужны тестам: они подменяют процесс съёмки и папки.
  ScreenshotService({
    NativeProcessStarter startProcess = _startProcess,
    Duration processTimeout = const Duration(minutes: 3),
    Future<Directory> Function() documentsDirectory =
        getApplicationDocumentsDirectory,
    Future<Directory> Function() temporaryDirectory = getTemporaryDirectory,
    Future<Directory> Function() supportDirectory =
        getApplicationSupportDirectory,
  })  : _start = startProcess,
        _processTimeout = processTimeout,
        _documentsDirectory = documentsDirectory,
        _temporaryDirectory = temporaryDirectory,
        _supportDirectory = supportDirectory;

  final NativeProcessStarter _start;

  /// Ограничивает запуск процесса и сохранение, но не работу человека
  /// в редакторе.
  final Duration _processTimeout;
  final Future<Directory> Function() _documentsDirectory;
  final Future<Directory> Function() _temporaryDirectory;
  final Future<Directory> Function() _supportDirectory;

  String? lastError;

  static final RegExp _temporaryName = RegExp(r'^ssm_text_\d+\.png$');

  /// Временные снимки режима «Текст», которые сейчас используются.
  final Map<String, RandomAccessFile> _inUse = <String, RandomAccessFile>{};

  /// Удаляет снимки режима «Текст», оставшиеся, если приложение закрыли
  /// до конца распознавания.
  Future<void> removeLeftovers() async =>
      removeLeftoverImages(await _temporaryDirectory(), _temporaryName);

  Future<Directory> getScreenshotDirectory() async {
    final documentsDirectory = await _documentsDirectory();
    final directory = Directory(
      p.join(documentsDirectory.path, 'SmartScreenshotManager', 'screenshots'),
    );
    await directory.create(recursive: true);
    return directory;
  }

  /// Компилирует нативный оверлей заранее, чтобы первая съёмка не тормозила.
  Future<void> warmUp() async {
    if (!Platform.isWindows) return;
    try {
      await _runNative(mode: 'warm', timeout: const Duration(minutes: 2));
    } catch (error) {
      debugPrint('Native warm-up failed: $error');
    }
  }

  Future<CaptureResult> capture(
    CaptureMode mode, {
    bool copyToClipboard = false,
    int delaySeconds = 0,
  }) async {
    lastError = null;
    if (!Platform.isWindows) {
      return const CaptureResult.failed(
        'Эта версия захвата поддерживает только Windows.',
      );
    }

    final File output;
    try {
      output = mode == CaptureMode.text
          ? await _newTempFile()
          : await _newScreenshotFile();
    } on FileSystemException catch (error) {
      lastError = 'Не удалось открыть папку для снимков ${error.path ?? ''}: '
          '${error.osError?.message ?? error.message}';
      return CaptureResult.failed(lastError!);
    }

    var hidden = false;
    try {
      // Если окно свёрнуто, его и так нет на экране — трогать не нужно.
      final minimized = await _safeBool(windowManager.isMinimized, false);
      final visible = await _safeBool(windowManager.isVisible, true);
      if (visible && !minimized) {
        await windowManager.hide();
        hidden = true;
        // Дать Windows доиграть анимацию скрытия, чтобы окно не попало в кадр.
        await Future<void>.delayed(const Duration(milliseconds: 320));
      }

      if (delaySeconds > 0) {
        await Future<void>.delayed(Duration(seconds: delaySeconds));
      }

      final result = await _runNative(
        mode: _modeName(mode),
        target: output.path,
        copy: copyToClipboard,
      );

      if (result.cancelled) {
        await deleteTemporaryFile(output);
        return const CaptureResult.cancelled();
      }
      if (!result.ok) {
        await deleteTemporaryFile(output);
        lastError = result.detail;
        return CaptureResult.failed(result.detail ?? 'неизвестная ошибка');
      }
      if (!await output.exists() || await output.length() == 0) {
        await deleteTemporaryFile(output);
        lastError = 'Windows не создала файл снимка.';
        return CaptureResult.failed(lastError!);
      }
      return CaptureResult.saved(output, clipboard: result.clipboard);
    } catch (error, stackTrace) {
      debugPrint('Screenshot capture failed: $error\n$stackTrace');
      lastError = error.toString();
      await deleteTemporaryFile(output);
      return CaptureResult.failed(error.toString());
    } finally {
      if (hidden) await _restoreWindow();
    }
  }

  /// Копирует готовый PNG в буфер обмена как изображение.
  /// Возвращает null при успехе или текст ошибки.
  Future<String?> copyImageToClipboard(File file) async {
    if (!Platform.isWindows) return 'Только Windows.';
    final result = await _runNative(
      mode: 'clip',
      target: file.path,
      timeout: const Duration(seconds: 30),
    );
    return result.ok ? null : (result.detail ?? 'неизвестная ошибка');
  }

  Future<void> deleteTemporaryFile(File? file) async {
    if (file == null) return;
    try {
      await _inUse.remove(file.path)?.close();
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('Temporary screenshot cleanup failed: $error');
    }
  }

  String _modeName(CaptureMode mode) {
    switch (mode) {
      case CaptureMode.region:
        return 'region';
      case CaptureMode.screen:
        return 'screen';
      case CaptureMode.allScreens:
        return 'all';
      case CaptureMode.text:
        return 'text';
    }
  }

  Future<bool> _safeBool(Future<bool> Function() read, bool fallback) async {
    try {
      return await read();
    } catch (_) {
      return fallback;
    }
  }

  Future<void> _restoreWindow() async {
    try {
      await windowManager.show();
      // Кратковременный always-on-top надёжно выводит окно вперёд даже если
      // Windows не даёт фокус процессу, не владеющему активным окном.
      await windowManager.setAlwaysOnTop(true);
      await windowManager.focus();
      await windowManager.setAlwaysOnTop(false);
    } catch (error) {
      debugPrint('Failed to restore application window: $error');
    }
  }

  Future<_NativeResult> _runNative({
    required String mode,
    String? target,
    bool copy = false,
    Duration? timeout,
  }) async {
    final limit = timeout ?? _processTimeout;
    final temp = await _temporaryDirectory();
    final resultFile = File(
      p.join(
        temp.path,
        'ssm_result_${DateTime.now().microsecondsSinceEpoch}.txt',
      ),
    );

    try {
      final paths = await NativeCapture.ensureInstalled(
        supportDirectory: await _supportDirectory(),
      );

      final process = await _start(
        'powershell.exe',
        <String>[
          '-NoLogo',
          '-NoProfile',
          '-NonInteractive',
          '-STA',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          paths.scriptPath,
        ],
        <String, String>{
          'SSM_MODE': mode,
          'SSM_OUT': target ?? '',
          'SSM_COPY': copy ? '1' : '0',
          'SSM_RESULT': resultFile.path,
          'SSM_DLL': paths.dllPath,
          'SSM_PARENT': pid.toString(),
        },
      );

      var timedOut = false;
      final finished = Completer<int>();
      Timer? limitTimer;
      void startLimit() {
        limitTimer?.cancel();
        limitTimer = Timer(limit, () {
          if (finished.isCompleted) return;
          timedOut = true;
          process.kill();
          finished.complete(-1);
        });
      }

      startLimit();
      unawaited(process.exitCode.then((code) {
        if (!finished.isCompleted) finished.complete(code);
      }));

      // Обязательно вычитываем потоки, иначе процесс может зависнуть на записи.
      final stderrBuffer = StringBuffer();
      final stderrSub = process.stderr
          .transform(systemEncoding.decoder)
          .listen(stderrBuffer.write);
      final stdoutSub = process.stdout
          .transform(systemEncoding.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        // Пока человек выделяет и рисует, время не ограничено.
        if (line == 'ssm:overlay-open') limitTimer?.cancel();
        if (line == 'ssm:overlay-closed' && !finished.isCompleted) startLimit();
      });

      final exitCode = await finished.future;
      limitTimer?.cancel();
      await stderrSub.cancel();
      await stdoutSub.cancel();

      String? text;
      if (await resultFile.exists()) {
        text = (await resultFile.readAsString()).trim();
      }

      if (text == 'ok') return const _NativeResult('ok');
      if (text == 'ok:copied') {
        return const _NativeResult('ok', null, CopyStatus.copied);
      }
      if (text == 'ok:copy-failed') {
        return const _NativeResult('ok', null, CopyStatus.failed);
      }
      if (text == 'cancel') return const _NativeResult('cancel');
      if (timedOut) {
        return const _NativeResult('error', 'Превышено время ожидания.');
      }

      var detail = '';
      if (text != null && text.isNotEmpty) {
        detail = text.replaceFirst(RegExp(r'^error:\s*'), '');
      } else if (stderrBuffer.toString().trim().isNotEmpty) {
        detail = stderrBuffer.toString().trim();
      } else {
        detail = 'PowerShell завершился с кодом $exitCode.';
      }
      return _NativeResult('error', _shorten(detail));
    } catch (error) {
      return _NativeResult('error', _shorten(error.toString()));
    } finally {
      try {
        if (await resultFile.exists()) await resultFile.delete();
      } catch (_) {}
    }
  }

  String _shorten(String value) {
    final single = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return single.length <= 400 ? single : '${single.substring(0, 400)}…';
  }

  Future<File> _newScreenshotFile() async {
    final directory = await getScreenshotDirectory();
    final stamp = DateFormat('yyyyMMdd_HHmmss_SSS').format(DateTime.now());
    return File(p.join(directory.path, 'screenshot_$stamp.png'));
  }

  /// Создаёт файл и держит его открытым до [deleteTemporaryFile]: удалить его
  /// в это время нельзя. Открыт он на чтение, чтобы процесс съёмки мог писать.
  Future<File> _newTempFile() async {
    final directory = await _temporaryDirectory();
    final file = File(
      p.join(
        directory.path,
        'ssm_text_${DateTime.now().microsecondsSinceEpoch}.png',
      ),
    );
    final created = await file.open(mode: FileMode.write);
    try {
      _inUse[file.path] = await file.open();
    } finally {
      await created.close();
    }
    return file;
  }
}
