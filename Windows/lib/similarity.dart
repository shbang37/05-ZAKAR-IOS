import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'photo.dart';

/// 유사 판별 (iOS PhotoManager·PhotoQualityScorer와 같은 규칙).
/// 값은 zakar_flutter/PARITY_SPEC.md §2·§3 — balanced 프리셋. 바꿀 때는 계약부터 고친다.
/// Apple의 FeaturePrint가 없어 애매한 구간은 Android와 같이 NCC로 확인하고, 얼굴·미학 점수는 없다.
const timeGapSeconds = 7, phashConfirm = 10, phashMaybe = 16;
const nccMin = 0.80;

class Features {
  Features(this.hash, this.gray64, this.sharpness, this.width, this.height);
  final Uint32List hash; // 63비트를 32비트 두 개로
  final Uint8List gray64;
  final double sharpness;
  final int width, height;
}

/// 촬영 간격이 7초 이내로 이어지는 사진끼리 묶는다 (최신순 입력, 2장 이상만).
List<List<Photo>> timeGroups(List<Photo> photos) {
  final groups = <List<Photo>>[];
  var current = <Photo>[];
  for (final photo in photos) {
    if (current.isNotEmpty && current.last.taken.difference(photo.taken).abs() > const Duration(seconds: timeGapSeconds)) {
      if (current.length > 1) groups.add(current);
      current = [];
    }
    current.add(photo);
  }
  if (current.length > 1) groups.add(current);
  return groups;
}

Future<Features?> readFeatures(Photo photo) async {
  try {
    var width = 0, height = 0;
    final codec = await openPhoto(photo, 512, onSize: (w, h) {
      width = w;
      height = h;
    });
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = image.width, h = image.height;
    image.dispose();
    if (data == null) return null;
    // 앱이 직접 못 읽는 형식은 원래 크기를 모른다 (0). 가로·세로 방향만 미리보기로 안다.
    return await compute(_analyze, (data.buffer.asUint8List(), w, h, width == 0 ? w : width, height == 0 ? h : height));
  } catch (_) {
    return null; // 깨진 사진은 묶지 않는다
  }
}

Features _analyze((Uint8List, int, int, int, int) input) {
  final (rgba, w, h, width, height) = input;
  final gray = Float64List(w * h);
  for (var i = 0; i < gray.length; i++) {
    gray[i] = 0.299 * rgba[i * 4] + 0.587 * rgba[i * 4 + 1] + 0.114 * rgba[i * 4 + 2];
  }
  final small = shrink(gray, w, h, 64);
  return Features(
    phash(shrink(gray, w, h, 32)),
    Uint8List.fromList([for (final v in small) v.round().clamp(0, 255)]),
    sharpness(shrink(gray, w, h, 128)), width, height,
  );
}

/// 넓이 평균으로 n×n으로 줄인다.
Float64List shrink(Float64List gray, int w, int h, int n) {
  final out = Float64List(n * n);
  for (var y = 0; y < n; y++) {
    final y0 = y * h ~/ n, y1 = math.max(y0 + 1, (y + 1) * h ~/ n);
    for (var x = 0; x < n; x++) {
      final x0 = x * w ~/ n, x1 = math.max(x0 + 1, (x + 1) * w ~/ n);
      var sum = 0.0;
      for (var j = y0; j < y1; j++) {
        for (var i = x0; i < x1; i++) {
          sum += gray[j * w + i];
        }
      }
      out[y * n + x] = sum / ((y1 - y0) * (x1 - x0));
    }
  }
  return out;
}

final _cosines = [for (var u = 0; u < 8; u++) [for (var x = 0; x < 32; x++) math.cos((2 * x + 1) * u * math.pi / 64)]];

/// 32×32 DCT의 왼쪽 위 8×8에서 첫 칸을 뺀 63비트
Uint32List phash(Float64List f) {
  final dct = <double>[];
  for (var v = 0; v < 8; v++) {
    for (var u = 0; u < 8; u++) {
      if (u == 0 && v == 0) continue;
      var sum = 0.0;
      for (var y = 0; y < 32; y++) {
        for (var x = 0; x < 32; x++) {
          sum += f[y * 32 + x] * _cosines[u][x] * _cosines[v][y];
        }
      }
      dct.add(sum / 16 * (u == 0 ? math.sqrt1_2 : 1) * (v == 0 ? math.sqrt1_2 : 1));
    }
  }
  final average = dct.reduce((a, b) => a + b) / 63, hash = Uint32List(2);
  for (var i = 0; i < 63; i++) {
    if (dct[i] > average) hash[i >> 5] |= 1 << (i & 31);
  }
  return hash;
}

int hamming(Uint32List a, Uint32List b) => _bits(a[0] ^ b[0]) + _bits(a[1] ^ b[1]);
int _bits(int v) {
  v = v - ((v >> 1) & 0x55555555);
  v = (v & 0x33333333) + ((v >> 2) & 0x33333333);
  return (((v + (v >> 4)) & 0x0f0f0f0f) * 0x01010101 & 0xffffffff) >> 24;
}

/// 정규화 상관계수 (-1~1). 한 가지 색뿐인 사진은 견줄 수 없어 -1.
double ncc(Uint8List a, Uint8List b) {
  var ma = 0.0, mb = 0.0;
  for (var i = 0; i < a.length; i++) {
    ma += a[i];
    mb += b[i];
  }
  ma /= a.length;
  mb /= b.length;
  var ab = 0.0, aa = 0.0, bb = 0.0;
  for (var i = 0; i < a.length; i++) {
    final x = a[i] - ma, y = b[i] - mb;
    ab += x * y;
    aa += x * x;
    bb += y * y;
  }
  return aa < 1e-6 || bb < 1e-6 ? -1 : ab / math.sqrt(aa * bb);
}

/// 라플라시안 분산 / 400 (128×128)
double sharpness(Float64List g) {
  const n = 128, count = (n - 2) * (n - 2);
  var sum = 0.0, squares = 0.0;
  for (var y = 1; y < n - 1; y++) {
    for (var x = 1; x < n - 1; x++) {
      final i = y * n + x, lap = g[i - n] + g[i + n] + g[i - 1] + g[i + 1] - 4 * g[i];
      sum += lap;
      squares += lap * lap;
    }
  }
  final mean = sum / count;
  return ((squares / count - mean * mean) / 400).clamp(0.0, 1.0);
}

/// 한 시간 묶음 안에서 비슷한 것끼리 다시 묶는다. 결과는 원래 순서를 지킨다.
List<List<int>> clusters(List<Features?> items) {
  final parent = List.generate(items.length, (i) => i);
  int find(int i) {
    while (parent[i] != i) {
      i = parent[i] = parent[parent[i]];
    }
    return i;
  }

  final maybe = <(int, int)>[];
  for (var i = 0; i < items.length; i++) {
    for (var j = i + 1; j < items.length; j++) {
      final a = items[i], b = items[j];
      if (a == null || b == null) continue;
      final distance = hamming(a.hash, b.hash);
      if (distance <= phashConfirm) {
        parent[find(j)] = find(i);
      } else if (distance <= phashMaybe) {
        maybe.add((i, j));
      }
    }
  }
  for (final (i, j) in maybe) {
    if (find(i) != find(j) && ncc(items[i]!.gray64, items[j]!.gray64) >= nccMin) parent[find(j)] = find(i);
  }
  final byRoot = <int, List<int>>{};
  for (var i = 0; i < items.length; i++) {
    (byRoot[find(i)] ??= []).add(i);
  }
  return [for (final g in byRoot.values) if (g.length > 1) g];
}
