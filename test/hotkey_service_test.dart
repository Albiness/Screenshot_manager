import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_screenshot_manager/services/hotkey_service.dart';

import 'support/home_harness.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    for (final name in <String>['hotkey_manager', 'hotkey_manager_event']) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('dev.leanflutter.plugins/$name'),
        (call) async {
          calls.add(call);
          return true;
        },
      );
    }
  });

  Future<List<String>> register(bool Function(int, int) isAvailable) =>
      HotkeyService(isAvailable: isAvailable)
          .register(onRegion: () async {}, onText: () async {});
  int registered() => calls.where((c) => c.method == 'register').length;

  test('свободные сочетания регистрируются без ошибок', () async {
    expect(await register((modifiers, key) => true), isEmpty);
    expect(registered(), 2);
  });

  test('о занятом сочетании сообщается, второе продолжает работать', () async {
    final errors = await register((modifiers, key) => key != 0x53);
    expect(errors.single, startsWith('Ctrl+Shift+S'));
    expect(registered(), 1);
  });

  test('Windows действительно сообщает о занятом сочетании', () {
    // Ctrl+Alt+Shift+F24: на обычной клавиатуре такой клавиши нет.
    const modifiers = 0x7, key = 0x87, id = 1;
    final user32 = DynamicLibrary.open('user32.dll');
    final hold = user32.lookupFunction<
        Int32 Function(IntPtr, Int32, Uint32, Uint32),
        int Function(int, int, int, int)>('RegisterHotKey');
    final release = user32.lookupFunction<Int32 Function(IntPtr, Int32),
        int Function(int, int)>('UnregisterHotKey');

    expect(isHotkeyAvailable(modifiers, key), isTrue);
    expect(hold(0, id, modifiers, key), isNot(0));
    expect(isHotkeyAvailable(modifiers, key), isFalse);
    release(0, id);
    expect(isHotkeyAvailable(modifiers, key), isTrue);
  });

  testWidgets('сообщение видно в окне', (tester) async {
    await withHome(
      tester,
      setUp: (home) => home.hotkeys.errors = <String>['Ctrl+Shift+S (занято)'],
      body: (home) async =>
          expect(find.textContaining('Ctrl+Shift+S (занято)'), findsOneWidget),
    );
  });
}
