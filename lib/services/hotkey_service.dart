import 'dart:async';
import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';

/// Проверяет, свободно ли глобальное сочетание клавиш.
///
/// Плагин hotkey_manager_windows не смотрит на ответ RegisterHotKey и всегда
/// сообщает об успехе, поэтому сочетание на мгновение занимается и сразу
/// освобождается здесь. [modifiers] и [keyCode] — коды MOD_* и VK_*.
bool isHotkeyAvailable(int modifiers, int keyCode) {
  const probeId = 0x5353;
  final user32 = DynamicLibrary.open('user32.dll');
  final register = user32.lookupFunction<
      Int32 Function(IntPtr, Int32, Uint32, Uint32),
      int Function(int, int, int, int)>('RegisterHotKey');
  final unregister = user32.lookupFunction<Int32 Function(IntPtr, Int32),
      int Function(int, int)>('UnregisterHotKey');
  if (register(0, probeId, modifiers, keyCode) == 0) return false;
  unregister(0, probeId);
  return true;
}

const int _modAlt = 0x1;
const int _modControl = 0x2;
const int _modShift = 0x4;

class HotkeyService {
  /// [isAvailable] подменяется в тестах.
  HotkeyService({
    bool Function(int modifiers, int keyCode) isAvailable = isHotkeyAvailable,
  }) : _isAvailable = isAvailable;

  final bool Function(int modifiers, int keyCode) _isAvailable;
  final List<HotKey> _registered = <HotKey>[];

  /// Регистрирует глобальные горячие клавиши.
  /// Возвращает список ошибок (например, если сочетание занято другой программой);
  /// сбой одной клавиши не мешает остальным.
  Future<List<String>> register({
    required Future<void> Function() onRegion,
    required Future<void> Function() onText,
  }) async {
    await hotKeyManager.unregisterAll();
    _registered.clear();
    final errors = <String>[];

    Future<void> add(
      String label,
      int modifiers,
      int keyCode,
      HotKey hotKey,
      Future<void> Function() handler,
    ) async {
      try {
        if (!_isAvailable(modifiers, keyCode)) {
          errors.add('$label (сочетание занято)');
          return;
        }
        await hotKeyManager.register(
          hotKey,
          keyDownHandler: (_) {
            unawaited(handler());
          },
        );
        _registered.add(hotKey);
      } catch (error) {
        errors.add('$label ($error)');
      }
    }

    await add(
      'Ctrl+Shift+S',
      _modControl | _modShift,
      0x53, // VK_S
      HotKey(
        key: PhysicalKeyboardKey.keyS,
        modifiers: <HotKeyModifier>[
          HotKeyModifier.control,
          HotKeyModifier.shift,
        ],
        scope: HotKeyScope.system,
      ),
      onRegion,
    );

    await add(
      'Ctrl+Alt+X',
      _modControl | _modAlt,
      0x58, // VK_X
      HotKey(
        key: PhysicalKeyboardKey.keyX,
        modifiers: <HotKeyModifier>[
          HotKeyModifier.control,
          HotKeyModifier.alt,
        ],
        scope: HotKeyScope.system,
      ),
      onText,
    );

    return errors;
  }

  Future<void> dispose() async {
    for (final hotKey in _registered) {
      try {
        await hotKeyManager.unregister(hotKey);
      } catch (_) {}
    }
    _registered.clear();
  }
}
