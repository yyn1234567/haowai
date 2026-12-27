import 'dart:io';

import 'attachments.dart';

// 公告当前处于哪个显示阶段
enum BlockPhase { normal, soon, ongoing, expired }

// 一条公告里的一个时间点或时间段
class BlockTime {
  const BlockTime({required this.start, this.end = 0, this.note = ''});

  final int start;
  final int end;

  // 时间说明；空表示用默认文案（时间段「时间」/时间点「截止时间」）
  final String note;

  bool get isRange => end > start;

  // 显示在时间前面的说明，空字段按时间类型给默认值
  String get label => note.isNotEmpty ? note : (isRange ? '时间' : '截止时间');

  BlockPhase phaseAt(int now) {
    if (isRange) {
      if (now > end) return BlockPhase.expired;
      if (now >= start) return BlockPhase.ongoing;
    } else {
      // 时间点是“截止时刻”，到点即结束
      if (now >= start) return BlockPhase.expired;
    }
    final untilStart = start - now;
    if (untilStart > 0 && untilStart <= 86400) return BlockPhase.soon;
    return BlockPhase.normal;
  }

  String? phaseLabel(BlockPhase phase) => switch (phase) {
    BlockPhase.ongoing => '正在进行',
    BlockPhase.soon => isRange ? '即将开始' : '即将截止',
    BlockPhase.expired => isRange ? '已结束' : '已截止',
    BlockPhase.normal => null,
  };

  bool sameAs(BlockTime other) =>
      start == other.start && end == other.end && note == other.note;

  factory BlockTime.fromJson(Map<String, dynamic> j) => BlockTime(
    start: (j['start'] as num?)?.toInt() ?? 0,
    end: (j['end'] as num?)?.toInt() ?? 0,
    note: (j['note'] as String?) ?? '',
  );

  Map<String, dynamic> toJson() => {'start': start, 'end': end, 'note': note};
}

// 一条公告的相关链接：说明可以为空，地址不能为空
class BlockLink {
  const BlockLink({this.text = '', required this.url});

  final String text;
  final String url;

  String get label => text.isNotEmpty ? text : '相关链接';

  bool sameAs(BlockLink other) => text == other.text && url == other.url;

  factory BlockLink.fromJson(Map<String, dynamic> j) => BlockLink(
    text: (j['text'] as String?) ?? '',
    url: (j['url'] as String?) ?? '',
  );

  Map<String, dynamic> toJson() => {'text': text, 'url': url};
}

// 一条公告：标题 + 正文 + 一个/多个时间，外加可选的图片、出处、相关链接
class Block {
  Block({
    required this.id,
    required this.title,
    required this.body,
    required List<BlockTime> times,
    this.images = const [],
    this.attachments = const [],
    this.source = '',
    List<BlockLink> links = const [],
  }) : times = _normalizeTimes(times),
       links = _normalizeLinks(links) {
    if (this.times.isEmpty) {
      throw ArgumentError('公告至少需要一个时间');
    }
  }

  final String id;
  final String title;
  final String body;

  // 全部时间，按开始时间从早到晚
  final List<BlockTime> times;

  // 图片文件名（本地内容哈希或服务端文件名），按显示顺序
  final List<String> images;
  final List<Attachment> attachments;

  // 出处
  final String source;

  // 相关链接（可以有多个）
  final List<BlockLink> links;

  bool get hasLink => links.isNotEmpty;

  // 链接说明为空时统一显示「相关链接」
  String get linkLabel => links.isEmpty ? '相关链接' : links.first.label;

  // 当前该显示的时间：第一个还没结束的；全部结束返回最后一个
  BlockTime activeTimeAt(int now) {
    for (final t in times) {
      if (t.phaseAt(now) != BlockPhase.expired) return t;
    }
    return times.last;
  }

  BlockPhase phaseAt(int now) => activeTimeAt(now).phaseAt(now);

  // 状态文字按当前时间判断
  String? phaseLabelAt(int now, BlockPhase phase) =>
      activeTimeAt(now).phaseLabel(phase);

  // 判断两条公告的业务内容是否一样；不看 id 和同步元数据
  bool sameContent(Block other) {
    if (title != other.title || body != other.body) return false;
    if (source != other.source) return false;
    if (links.length != other.links.length) return false;
    for (var i = 0; i < links.length; i++) {
      if (!links[i].sameAs(other.links[i])) return false;
    }
    if (times.length != other.times.length) return false;
    for (var i = 0; i < times.length; i++) {
      if (!times[i].sameAs(other.times[i])) return false;
    }
    if (attachments.length != other.attachments.length) return false;
    for (var i = 0; i < attachments.length; i++) {
      if (attachments[i] != other.attachments[i]) return false;
    }
    if (images.length != other.images.length) return false;
    for (var i = 0; i < images.length; i++) {
      if (images[i] != other.images[i]) return false;
    }
    return true;
  }

  factory Block.fromJson(Map<String, dynamic> j) {
    final rawTimes = j['times'];
    final times = <BlockTime>[];
    if (rawTimes is List) {
      times.addAll(
        rawTimes
            .whereType<Map>()
            .map((e) => BlockTime.fromJson(Map<String, dynamic>.from(e)))
            .toList(growable: false),
      );
    }

    final rawLinks = j['links'];
    final links = <BlockLink>[];
    if (rawLinks is List) {
      links.addAll(
        rawLinks
            .whereType<Map>()
            .map((e) => BlockLink.fromJson(Map<String, dynamic>.from(e)))
            .toList(growable: false),
      );
    }

    return Block(
      id: j['id'] as String,
      title: (j['title'] as String?) ?? '',
      body: (j['body'] as String?) ?? '',
      times: times,
      attachments: [
        for (final f in (j['attachments'] as List?) ?? [])
          Attachment.fromJson(Map<String, dynamic>.from(f as Map)),
      ],
      images: ((j['images'] as List?) ?? const []).whereType<String>().toList(
        growable: false,
      ),
      source: (j['source'] as String?) ?? '',
      links: links,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'times': times.map((e) => e.toJson()).toList(),
    'images': images,
    'attachments': attachments.map((e) => e.toJson()).toList(),
    'source': source,
    'links': links.map((e) => e.toJson()).toList(),
  };
}

// 时间按开始时间排序；不去重，重复开始时间留给校验报错，避免静默合并数据
List<BlockTime> _normalizeTimes(List<BlockTime> times) {
  final out = List<BlockTime>.of(times);
  out.sort((a, b) {
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : a.end.compareTo(b.end);
  });
  return List.unmodifiable(out);
}

List<BlockLink> _normalizeLinks(List<BlockLink> links) {
  final seen = <String>{};
  final out = <BlockLink>[];
  for (final l in links) {
    if (l.url.isEmpty) continue;
    final key = '${l.text}|${l.url}';
    if (seen.add(key)) out.add(l);
  }
  return List.unmodifiable(out);
}

// 列表/导出统一的显示顺序：只按时间排，正常在前，已完成居中，已过期置底
List<Block> orderForDisplay(
  Iterable<Block> items,
  int now, {
  Set<String> completed = const {},
  Set<String> pinned = const {},
}) {
  final active = <Block>[];
  final done = <Block>[];
  final expired = <Block>[];
  for (final b in items) {
    if (b.phaseAt(now) == BlockPhase.expired) {
      expired.add(b);
    } else if (completed.contains(b.id)) {
      done.add(b);
    } else {
      active.add(b);
    }
  }

  int byStart(Block a, Block b) {
    final c = a.activeTimeAt(now).start.compareTo(b.activeTimeAt(now).start);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  // 已过期的按最近结束的在前，刚结束的留在列表最上面
  int byLastStartDesc(Block a, Block b) {
    final c = b.times.last.start.compareTo(a.times.last.start);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  List<Block> pinFirst(List<Block> group, int Function(Block, Block) compare) {
    final sorted = List<Block>.of(group)..sort(compare);
    if (pinned.isEmpty) return sorted;
    return [
      ...sorted.where((b) => pinned.contains(b.id)),
      ...sorted.where((b) => !pinned.contains(b.id)),
    ];
  }

  return [
    ...pinFirst(active, byStart),
    ...pinFirst(done, byStart),
    ...pinFirst(expired, byLastStartDesc),
  ];
}

// /api/release 里的最新版本信息
class UpdateInfo {
  static const defaultWebsite = 'https://board.yyn123.cn';

  const UpdateInfo({
    required this.version,
    required this.url,
    this.password = '',
    this.notes = '',
    this.windowsUrl = '',
    this.windowsPassword = '',
    this.website = defaultWebsite,
    this.sha256 = '',
    this.windowsSha256 = '',
    this.signature = '',
  });

  final String version;
  final String url;
  final String password;
  final String notes;
  final String windowsUrl;
  final String windowsPassword;
  final String website;
  final String sha256, windowsSha256, signature;

  String get downloadUrl =>
      Platform.isWindows && windowsUrl.isNotEmpty ? windowsUrl : url;

  String get downloadPassword =>
      Platform.isWindows && windowsUrl.isNotEmpty ? windowsPassword : password;

  factory UpdateInfo.fromJson(Map<String, dynamic> j) => UpdateInfo(
    version: (j['version'] as String?)?.trim() ?? '',
    url: (j['url'] as String?)?.trim() ?? '',
    password: (j['password'] as String?)?.trim() ?? '',
    notes: (j['notes'] as String?)?.trim() ?? '',
    windowsUrl:
        ((j['windows'] as Map?)?['url'] as String?)?.trim() ??
        (j['windows_url'] as String?)?.trim() ??
        '',
    windowsPassword:
        ((j['windows'] as Map?)?['password'] as String?)?.trim() ??
        (j['windows_password'] as String?)?.trim() ??
        '',
    sha256: j['sha256'] as String? ?? '',
    windowsSha256: (j['windows'] as Map?)?['sha256'] as String? ?? '',
    signature: j['signature'] as String? ?? '',
    website: (j['website'] as String?)?.trim() ?? defaultWebsite,
  );
}

// /api/health 的返回
class HealthInfo {
  const HealthInfo({required this.now});

  final int now;

  factory HealthInfo.fromJson(Map<String, dynamic> j) {
    return HealthInfo(now: (j['now'] as num?)?.toInt() ?? 0);
  }
}

// 比较版本号：a>b 返回正数，相等 0，a<b 负数
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    final core = v.split('+').first.split('-').first.trim();
    return core
        .split('.')
        .map((s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
  }

  final x = parts(a);
  final y = parts(b);
  final n = x.length > y.length ? x.length : y.length;
  for (var i = 0; i < n; i++) {
    final xi = i < x.length ? x[i] : 0;
    final yi = i < y.length ? y[i] : 0;
    if (xi != yi) return xi - yi;
  }
  return 0;
}
