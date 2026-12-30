import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:zakar_windows/native.dart';

/// Windows 휴지통 흉내
class FakeNative extends Native {
  FakeNative({this.home});
  final Directory? home;
  final recycled = <String>[];
  final results = <String, RecycleResult>{};
  @override
  String? picturesFolder() => home?.path;
  @override
  Future<RecycleResult> recycle(String path) async {
    final result = results[p.basename(path)] ?? RecycleResult.recycled;
    if (result == RecycleResult.recycled) {
      File(path).deleteSync();
      recycled.add(p.basename(path));
    }
    return result;
  }
}

/// Windows는 쓰는 중인 파일을 지우지 못한다. 뒤에서 하던 저장이 끝날 때까지 다시 해 본다.
Future<void> removeTemp(Directory dir) async {
  for (var i = 0; ; i++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      if (i == 50) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// 장면(seed)이 같으면 닮은 사진이 된다. detail을 끄면 흐린 사진.
Future<File> picture(Directory dir, String name, int seed, DateTime taken, {double shift = 0, bool detail = true}) async {
  final recorder = ui.PictureRecorder(), canvas = ui.Canvas(recorder), random = math.Random(seed);
  const w = 600.0, h = 420.0;
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()
    ..shader = ui.Gradient.linear(ui.Offset.zero, const ui.Offset(0, h), [
      ui.Color(0xFF000000 | random.nextInt(0xFFFFFF)), ui.Color(0xFF000000 | random.nextInt(0xFFFFFF)),
    ]));
  for (var i = 0; i < 9; i++) {
    final at = ui.Offset(random.nextDouble() * w + shift, random.nextDouble() * h), r = 25 + random.nextDouble() * 70;
    canvas.drawCircle(at, r, ui.Paint()..color = ui.Color(0xFF000000 | random.nextInt(0xFFFFFF)));
  }
  if (detail) {
    for (var x = 0.0; x < w; x += 12) {
      canvas.drawLine(ui.Offset(x, h * 0.8), ui.Offset(x + 6, h), ui.Paint()..strokeWidth = 3..color = const ui.Color(0xFFFFFFFF));
    }
  }
  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File(p.join(dir.path, name))..createSync(recursive: true);
  file
    ..writeAsBytesSync(bytes!.buffer.asUint8List())
    ..setLastModifiedSync(taken);
  return file;
}

/// 닮은 4장, 닮은 2장, 따로 찍은 4장
Future<void> makeAlbum(Directory dir) async {
  final day = DateTime(2026, 8, 15, 14);
  for (var i = 0; i < 4; i++) {
    await picture(dir, '찬양 $i.png', 1, day.add(Duration(seconds: i * 2)), shift: i * 3, detail: i == 2);
  }
  for (var i = 0; i < 2; i++) {
    await picture(dir, '식사 $i.png', 22, day.subtract(Duration(hours: 1, seconds: i * 3)), shift: i * 4);
  }
  for (var i = 0; i < 4; i++) {
    await picture(dir, '행사/단체 $i.png', 40 + i * 7, day.subtract(Duration(hours: 3 + i)));
  }
}
