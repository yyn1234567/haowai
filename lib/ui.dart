import 'package:flutter/material.dart';

import 'theme.dart';

// 全 App 共用的间距、圆角和字号。新页面只用这里的值
abstract final class AppSpace {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 20;
  static const double xxl = 24;

  // 页面左右留白
  static const double gutter = 20;
}

abstract final class AppRadius {
  static const double small = 8;
  static const double medium = 12;
  static const double large = 18;
}

abstract final class AppType {
  static const TextStyle pageTitle = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
  );
  static const TextStyle sectionTitle = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );
  static const TextStyle body = TextStyle(fontSize: 14, height: 1.45);
  static const TextStyle metadata = TextStyle(fontSize: 12);
}

// 字段名 / 小标签：12 号、次要色
class AppLabel extends StatelessWidget {
  const AppLabel(this.text, {super.key, this.bottom = AppSpace.xs});

  final String text;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: AppColors.of(context).meta,
        ),
      ),
    );
  }
}

// 设置页 / 状态页的分段标题
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.gutter,
        AppSpace.l + 2,
        AppSpace.gutter,
        AppSpace.xs,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
          color: AppColors.of(context).meta,
        ),
      ),
    );
  }
}

// 行尾的当前值：比正文弱一点，和右侧箭头一起构成「可进入」的暗示
class ValueText extends StatelessWidget {
  const ValueText(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        color: color ?? AppColors.of(context).body,
      ),
    );
  }
}

extension FirstOrNullX<T> on Iterable<T> {
  T? get firstOrNull {
    final it = iterator;
    return it.moveNext() ? it.current : null;
  }
}
