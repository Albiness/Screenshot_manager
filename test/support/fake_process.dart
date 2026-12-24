import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Управляемый из теста процесс съёмки.
class FakeProcess implements Process {
  final StreamController<List<int>> _out = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  bool killed = false;

  void line(String text) => _out.add(utf8.encode('$text\r\n'));

  void finish([int code = 0]) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  int get pid => 0;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    finish(-1);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
