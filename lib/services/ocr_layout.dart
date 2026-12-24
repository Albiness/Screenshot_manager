import 'dart:math' as math;

/// Кусок текста с координатами на картинке.
///
/// Windows OCR возвращает слова, уже собранные в такие куски, и не объединяет
/// в один кусок слова, между которыми широкий промежуток. Поэтому номер пункта
/// и его текст — разные куски, как и строки соседних колонок.
class TextFragment {
  const TextFragment(this.text, this.left, this.top, this.width, this.height);

  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  double get centerY => top + height / 2;
}

// Все допуски — доли высоты текста, а не пиксели.

/// На сколько куски должны перекрываться по высоте, чтобы быть одной строкой.
const double _sameLineOverlap = 0.5;

/// С какой ширины промежуток считается границей колонок.
const double _columnGap = 1.5;

/// Как далеко номер или маркер может стоять от своего пункта.
const double _markerGap = 6;

/// Во сколько раз номер может быть выше своего пункта. Крупное число рядом с
/// мелким текстом — не номер.
const double _markerHeight = 2;

/// На каком расстоянии строка без соседа ещё относится к колонкам.
const double _columnRowGap = 3;

/// Номер («1.», «10)», «2.1.», «а)», «iv.») или маркер списка целиком.
/// Windows OCR часто читает 3 как З, 0 как О, а мелкую «6.» как «б» без точки,
/// такие номера тоже подходят.
final RegExp _marker = RegExp(
  r'^(?:'
  r'\(?[\dЗзОоOo]{1,3}(?:\.[\dЗзОоOo]{1,3})*[.):]?'
  r'|\(?\p{L}[.)]?'
  r'|[ivxIVX]{1,4}[.)]'
  r'|[•·●○◦▪■□‣►\-–—*+]'
  r')$',
  unicode: true,
);

/// Собирает текст так, как он расположен на картинке: куски на одной высоте —
/// в одну строку слева направо, строки — сверху вниз, колонки — по очереди.
String layoutText(Iterable<TextFragment> fragments) {
  final visible = fragments
      .where((f) => f.text.trim().isNotEmpty && f.width > 0 && f.height > 0)
      .toList();
  final lines = <String>[];
  _read(_attachMarkers(visible), lines);
  return lines.join('\n');
}

/// Переносы строк для буфера обмена Windows: часть программ не понимает «\n».
String clipboardText(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');

bool _sameLine(TextFragment a, TextFragment b) {
  final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  return overlap >= _sameLineOverlap * math.min(a.height, b.height);
}

/// Объединяет номера и маркеры с их пунктами до поиска колонок, иначе столбик
/// номеров сам выглядит как узкая колонка.
List<TextFragment> _attachMarkers(List<TextFragment> source) {
  final result = List<TextFragment>.of(source);
  final markers = source.where((f) => _marker.hasMatch(f.text.trim())).toList()
    ..sort((a, b) => b.left.compareTo(a.left));

  for (final marker in markers) {
    TextFragment? item;
    var gapBefore = double.infinity;
    for (final other in result) {
      if (identical(other, marker) || !_sameLine(marker, other)) continue;
      if (other.left >= marker.right) {
        if (item == null || other.left < item.left) item = other;
      } else if (other.right <= marker.left) {
        gapBefore = math.min(gapBefore, marker.left - other.right);
      }
    }
    if (item == null) continue;
    if (marker.height > _markerHeight * item.height) continue;

    final gap = item.left - marker.right;
    if (gap > _markerGap * math.max(marker.height, item.height)) continue;
    // Число в середине таблицы — не номер пункта: слева у него тоже сосед.
    if (gapBefore < gap * 1.5) continue;

    final top = math.min(marker.top, item.top);
    result
      ..remove(marker)
      ..remove(item)
      ..add(
        TextFragment(
          '${marker.text.trim()} ${item.text.trim()}',
          marker.left,
          top,
          item.right - marker.left,
          math.max(marker.bottom, item.bottom) - top,
        ),
      );
  }
  return result;
}

List<List<TextFragment>> _groupRows(List<TextFragment> fragments) {
  final sorted = List<TextFragment>.of(fragments)
    ..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <List<TextFragment>>[];
  for (final fragment in sorted) {
    // Со всеми сразу: крупный текст не должен склеить две мелкие строки рядом.
    final row = rows.reversed
        .where((row) => row.every((other) => _sameLine(fragment, other)))
        .firstOrNull;
    row == null ? rows.add(<TextFragment>[fragment]) : row.add(fragment);
  }
  for (final row in rows) {
    row.sort((a, b) => a.left.compareTo(b.left));
  }
  return rows;
}

void _read(List<TextFragment> fragments, List<String> lines) {
  if (fragments.isEmpty) return;
  final rows = _groupRows(fragments);
  final columns = _findColumns(rows);
  if (columns == null) {
    for (final row in rows) {
      lines.add(row.map((f) => f.text.trim()).join(' '));
    }
    return;
  }

  final inside = rows.sublist(columns.first, columns.last + 1).expand((r) => r);
  _read(rows.sublist(0, columns.first).expand((r) => r).toList(), lines);
  _read(inside.where((f) => f.right <= columns.left).toList(), lines);
  _read(inside.where((f) => f.left >= columns.right).toList(), lines);
  _read(rows.sublist(columns.last + 1).expand((r) => r).toList(), lines);
}

/// Свободная вертикальная полоса [left]..[right] в строках [first]..[last].
typedef _Gutter = ({int first, int last, double left, double right});

/// Ищет самый высокий широкий промежуток, общий для нескольких строк подряд.
_Gutter? _findColumns(List<List<TextFragment>> rows) {
  _Gutter? best;
  for (var index = 0; index < rows.length; index++) {
    final row = rows[index];
    for (var i = 1; i < row.length; i++) {
      final a = row[i - 1];
      final b = row[i];
      final minWidth = _columnGap * math.max(a.height, b.height);
      if (b.left - a.right < minWidth) continue;

      var gutter = (first: index, last: index, left: a.right, right: b.left);
      gutter = _extend(rows, gutter, minWidth, -1);
      gutter = _extend(rows, gutter, minWidth, 1);

      final size = gutter.last - gutter.first;
      // Промежуток в единственной строке — не колонки.
      if (size == 0) continue;
      if (best == null || size > best.last - best.first) best = gutter;
    }
  }
  return best;
}

_Gutter _extend(
  List<List<TextFragment>> rows,
  _Gutter start,
  double minWidth,
  int step,
) {
  var gutter = start;
  var previous = step < 0 ? start.first : start.last;
  for (var index = previous + step;
      index >= 0 && index < rows.length;
      previous = index, index += step) {
    var left = gutter.left;
    var right = gutter.right;
    var onLeft = false;
    var onRight = false;
    for (final fragment in rows[index]) {
      if (fragment.left + fragment.width / 2 < (left + right) / 2) {
        left = math.max(left, fragment.right);
        onLeft = true;
      } else {
        right = math.min(right, fragment.left);
        onRight = true;
      }
    }
    if (right - left < minWidth) break; // строка пересекает промежуток
    if (!(onLeft && onRight) && _distance(rows[previous], rows[index]) >
        _columnRowGap * _height(rows[index])) {
      break; // отдельный текст ниже или выше колонок
    }
    gutter = (
      first: math.min(gutter.first, index),
      last: math.max(gutter.last, index),
      left: left,
      right: right,
    );
  }
  return gutter;
}

double _height(List<TextFragment> row) => row.map((f) => f.height).reduce(math.max);

double _distance(List<TextFragment> a, List<TextFragment> b) {
  double top(List<TextFragment> row) => row.map((f) => f.top).reduce(math.min);
  double bottom(List<TextFragment> row) =>
      row.map((f) => f.bottom).reduce(math.max);
  return math.max(top(a), top(b)) - math.min(bottom(a), bottom(b));
}
