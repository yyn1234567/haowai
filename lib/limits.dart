import 'model.dart';

// 字段和数量的统一上限，按 Unicode 码点（runes）计算，和服务端保持一致。
const maxTitleRunes = 40;
const maxBodyRunes = 5000;
const maxSourceRunes = 40;
const maxTimeNoteRunes = 30;
const maxLinkTextRunes = 20;
const maxLinkURLRunes = 1000;
const maxTimes = 20;
const maxLinks = 10;
const maxImages = 9;

// 校验一条公告的业务字段；没问题返回 null。
String? validateBlockDraft({
  required String title,
  required String body,
  required String source,
  required List<BlockTime> times,
  required List<BlockLink> links,
  List<String> images = const [],
}) {
  if (title.isEmpty) return '标题不能为空';
  if (title.runes.length > maxTitleRunes) return '标题最多 $maxTitleRunes 个字';
  if (body.runes.length > maxBodyRunes) return '内容最多 $maxBodyRunes 个字';
  if (source.runes.length > maxSourceRunes) return '出处最多 $maxSourceRunes 个字';
  if (times.isEmpty) return '至少要有一个时间';
  if (times.length > maxTimes) return '最多 $maxTimes 个时间';

  final starts = <int>{};
  for (final t in times) {
    if (t.start <= 0) return '时间不能为空';
    if (!starts.add(t.start)) return '有两个时间开始时间相同，请调整';
    if (t.end != 0 && t.end <= t.start) return '结束时间要晚于开始时间';
    if (t.note.runes.length > maxTimeNoteRunes) {
      return '时间说明最多 $maxTimeNoteRunes 个字';
    }
  }

  if (links.length > maxLinks) return '最多 $maxLinks 个链接';
  for (final l in links) {
    if (l.text.runes.length > maxLinkTextRunes) {
      return '链接说明最多 $maxLinkTextRunes 个字';
    }
    if (l.url.runes.length > maxLinkURLRunes) {
      return '链接地址最多 $maxLinkURLRunes 个字';
    }
  }

  if (images.length > maxImages) return '最多 $maxImages 张图片';
  return null;
}

// 已经是一条 Block 时直接校验。
String? validateBlock(Block block) => validateBlockDraft(
  title: block.title,
  body: block.body,
  source: block.source,
  times: block.times,
  links: block.links,
  images: block.images,
);
