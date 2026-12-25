import 'package:intl/intl.dart';

import 'limits.dart';
import 'model.dart';
import 'time_display.dart';

// 导出/导入用的纯文本格式

const imageMarker = '[图片]';
const _sourcePrefix = '出处 ';
const _timeFmt = 'yyyy-MM-dd HH:mm';
const _escape = '\\';

// 最后一行是“时间说明 + 时间”；说明可以为空
final _timeLineRe = RegExp(
  r'^(.*?)\s*(\d{4}-\d{2}-\d{2} \d{2}:\d{2})(?:\s*(?:-|~)\s*(.+))?$',
);
// 旧版导出文件里链接行带“链接 ”前缀；新版只有“说明 地址”
final _linkRe = RegExp(r'^链接\s*[：:]?\s*(.*)$');
// 说明不能为空，避免把正文里单独一行 URL 误认成链接
final _urlLineRe = RegExp(r'^(\S.*?)\s+(https?://\S+)$');

String buildExportText(List<Block> blocks) {
  return blocks.map(_buildBlock).join('\n\n');
}

String buildCopyText(List<Block> blocks) =>
    blocks.map((b) => _buildBlock(b, copy: true)).join('\n\n');

String _buildBlock(Block b, {bool copy = false}) {
  final lines = <String>[b.title];
  if (b.body.isNotEmpty) {
    for (final line in b.body.split('\n')) {
      lines.add(!copy && _needsEscape(line) ? '$_escape$line' : line);
    }
  }
  if (b.source.isNotEmpty) lines.add('$_sourcePrefix${b.source}');
  for (final link in b.links) {
    // 说明为空时保留默认值「相关链接」
    final text = link.text.isEmpty ? '相关链接' : link.text;
    lines.add('$text ${link.url}');
  }
  if (!copy) {
    if (b.images.isNotEmpty) lines.add(imageMarker);
    for (final file in b.attachments) {
      lines.add('[附件] ${file.name}');
    }
  }
  for (final t in b.times) {
    lines.add('${t.label} ${formatExportTimeOf(t)}');
  }
  return lines.join('\n');
}

// 正文里有长得像元信息/时间/分隔格式的行：导出时加一个反斜杠，导入时原样还原。
bool _needsEscape(String line) {
  final t = line.trim();
  return t.startsWith(_escape) ||
      t == imageMarker ||
      t.startsWith('[附件] ') ||
      _timeLineRe.hasMatch(t) ||
      _sourceRe.hasMatch(t) ||
      _linkRe.hasMatch(t) ||
      _urlLineRe.hasMatch(t);
}

bool _isTimeLine(String line) {
  final t = line.trim();
  return !t.startsWith(_escape) && _timeLineRe.hasMatch(t);
}

class ImportedBlock {
  const ImportedBlock({
    required this.title,
    required this.body,
    required this.times,
    this.source = '',
    this.links = const [],
  });

  final String title;
  final String body;
  final List<BlockTime> times;
  final String source;
  final List<BlockLink> links;
}

List<ImportedBlock> parseExportText(String raw) {
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  final out = <ImportedBlock>[];
  var buf = <String>[];

  for (final line in text.split('\n')) {
    if (line.trim().isEmpty) {
      if (buf.isNotEmpty && _isTimeLine(buf.last)) {
        out.add(_parseBlock(buf));
        buf = [];
      } else if (buf.isNotEmpty) {
        // 正文内部允许空行；只有“时间行后面”的空行才是公告分隔符
        buf.add('');
      }
      continue;
    }
    buf.add(line);
  }

  while (buf.isNotEmpty && buf.last.trim().isEmpty) {
    buf.removeLast();
  }
  if (buf.isNotEmpty) out.add(_parseBlock(buf));

  if (out.isEmpty) throw const FormatException('文件里没有找到公告');
  return out;
}

ImportedBlock _parseBlock(List<String> lines) {
  if (lines.length < 2) {
    throw const FormatException('每条公告需要标题和时间');
  }

  // 从下往上收集连续的时间行；有多个时间时它们都排在最后
  final timeLines = <String>[];
  var cursor = lines.length;
  while (cursor > 1 && _isTimeLine(lines[cursor - 1])) {
    timeLines.insert(0, lines[cursor - 1].trim());
    cursor--;
  }
  if (timeLines.isEmpty) {
    throw FormatException('“${lines.first.trim()}”最后一行不是时间');
  }

  final title = lines.first.trim();
  if (title.isEmpty) throw const FormatException('标题不能为空');
  if (title.runes.length > maxTitleRunes) {
    throw FormatException('“$title”标题超过 $maxTitleRunes 个字');
  }
  if (timeLines.length > maxTimes) {
    throw FormatException('“$title”时间超过 $maxTimes 个');
  }

  final times = <BlockTime>[];
  final starts = <int>{};
  for (final line in timeLines) {
    final m = _timeLineRe.firstMatch(line)!;
    final note = (m.group(1) ?? '').trim();
    final startText = m.group(2)!.trim();
    final endText = (m.group(3) ?? '').trim();

    final start = _parseTime(startText, title, '时间');
    var end = 0;
    if (endText.isNotEmpty) {
      end = _parseTime(endText, title, '结束时间');
      if (end <= start) end = 0; // 不晚于开始就按时间点
    }
    if (!starts.add(start)) {
      throw FormatException('“$title”有两个时间开始时间相同');
    }
    // 默认文案（时间段「时间」/时间点「截止时间」）不单独存
    final defaultNote = end > 0 ? '时间' : '截止时间';
    final timeNote = note == defaultNote ? '' : note;
    if (timeNote.runes.length > maxTimeNoteRunes) {
      throw FormatException('“$title”时间说明太长');
    }
    times.add(BlockTime(start: start, end: end, note: timeNote));
  }

  // 时间行上面是可选的附加信息：出处、链接、[图片]
  var source = '';
  final links = <BlockLink>[];

  while (cursor > 1) {
    final line = lines[cursor - 1].trim();
    if (line.startsWith(_escape)) break;
    if (line == imageMarker || line.startsWith('[附件] ')) {
      // [图片] 只是标记，TXT 里没有图片数据
      cursor--;
      continue;
    }
    final sm = _sourceRe.firstMatch(line);
    if (sm != null) {
      source = sm.group(1)!.trim();
      cursor--;
      continue;
    }
    // 兼容旧格式“链接 说明 地址”
    final lm = _linkRe.firstMatch(line);
    if (lm != null) {
      final parsed = _splitLink(lm.group(1)!.trim());
      if (parsed.$2.isEmpty) break;
      links.insert(0, BlockLink(text: parsed.$1, url: parsed.$2));
      cursor--;
      continue;
    }
    // 新格式“说明 地址”，最后一个词是 http(s) 地址
    final um = _urlLineRe.firstMatch(line);
    if (um != null) {
      links.insert(
        0,
        BlockLink(
          text: _cleanLinkText(um.group(1)!.trim()),
          url: um.group(2)!.trim(),
        ),
      );
      cursor--;
      continue;
    }
    break;
  }

  final body = lines
      .sublist(1, cursor)
      .map((l) => l.startsWith(_escape) ? l.substring(1) : l)
      .join('\n')
      .trim();

  if (body.runes.length > maxBodyRunes) {
    throw FormatException('“$title”正文超过 $maxBodyRunes 个字');
  }
  if (source.runes.length > maxSourceRunes) {
    throw FormatException('“$title”出处太长');
  }
  if (links.length > maxLinks) throw FormatException('“$title”链接太多');
  for (final l in links) {
    if (l.text.runes.length > maxLinkTextRunes) {
      throw FormatException('“$title”链接说明太长');
    }
    if (l.url.runes.length > maxLinkURLRunes) {
      throw FormatException('“$title”链接地址太长');
    }
  }

  return ImportedBlock(
    title: title,
    body: body,
    times: times,
    source: source,
    links: links,
  );
}

final _sourceRe = RegExp(r'^出处\s*[：:]?\s*(.*)$');

// 旧格式“链接 说明 地址”里的说明和地址分开；只有一个词就当地址
(String, String) _splitLink(String rest) {
  if (rest.isEmpty) return ('', '');
  final parts = rest.split(RegExp(r'\s+'));
  if (parts.length == 1) return ('', parts.first);
  return (
    _cleanLinkText(parts.sublist(0, parts.length - 1).join(' ')),
    parts.last,
  );
}

// 导出时说明为空会写成默认值「相关链接」，导入时还原成空
String _cleanLinkText(String text) => text == '相关链接' ? '' : text;

int _parseTime(String text, String title, String field) {
  try {
    return DateFormat(_timeFmt).parseStrict(text).millisecondsSinceEpoch ~/
        1000;
  } catch (_) {
    throw FormatException('“$title”的$field格式不对');
  }
}
