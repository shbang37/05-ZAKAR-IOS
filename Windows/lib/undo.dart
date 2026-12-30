import 'package:flutter/foundation.dart';

class _Action {
  _Action(this.name, this.redo, this.undo);
  final String name;
  final VoidCallback redo, undo;
}

/// 앱 전체에서 하나만 쓰는 되돌리기 기록. 사진은 순번이 아니라 id로 기억해야 한다.
class UndoStack {
  final _done = <_Action>[], _undone = <_Action>[];

  /// 지금 실행하고, 되돌리는 방법을 함께 적는다.
  void run(String name, VoidCallback redo, VoidCallback undo) {
    redo();
    _done.add(_Action(name, redo, undo));
    _undone.clear();
  }

  String? undo() => _step(_done, _undone, (a) => a.undo());
  String? redo() => _step(_undone, _done, (a) => a.redo());

  String? _step(List<_Action> from, List<_Action> to, void Function(_Action) work) {
    if (from.isEmpty) return null;
    final action = from.removeLast();
    work(action);
    to.add(action);
    return action.name;
  }

  void clear() {
    _done.clear();
    _undone.clear();
  }
}
