// 设置页「缓存进度」ⓘ 明细面板：数量组成（一项一行）+ 占用拆解。
//
// 2026-12-07 由进度行下的小字行收纳而来——单行塞六组「label 数字」窄屏
// 折行难读，且回收站/占用拆解塞不下。行式排版（子项缩进、数值右对齐）
// 超出 settings_screen 的 _NoteInfoPanel 单段文本能力，经 _InfoHintButton
// 的 panelBuilder 挂进同一下拉家族。
//
// 独立成文件而非 settings_screen.dart 内的私有类，是为了让 widget 测试能
// 直接 pump：首版 _row 把 Expanded 包在 Padding 里（非 Flex 直接子级），
// debug 是断言、release 断言剥除后类型转换抛错，真机上整个面板渲染成深
// 底黄 ⚠ 占位（main.dart 覆写的 ErrorWidget）——当时 analyze 与既有测试
// 全绿，因为这个面板从未被渲染过。回归见 settings_cache_breakdown_test。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:visort_flutter/core/i18n/i18n.dart';
import 'package:visort_flutter/core/theme/app_colors.dart';

/// fullCacheStats 轮询快照（缓存区 State 字段 / 结果 cast / 本面板参数
/// 共用）。字段语义见 MediaStoreChannel.fullCacheStats doc。
typedef CacheUsage = ({
  int cached,
  int total,
  int smallExempt,
  int gifCount,
  int trashedCount,
  int full,
  int thumb,
});

/// 设置区字节量显示：KB 取整；MB <10 一位小数、≥10 取整；GB 一位小数。
String fmtCacheBytes(int bytes) {
  final mb = bytes / (1024 * 1024);
  if (mb < 1) return '${(bytes / 1024).round()} KB';
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}

/// 明细面板。口径：总数 = total + GIF；未缓存 = 总数 − 已缓存；待生成 =
/// 未缓存 − GIF − 小图（cached 残留旧小图 blob 时轻微偏差，展示口径）。
/// 回收站张数已计入总数（fullCacheStats 的 MATCH_INCLUDE 口径，Kotlin 侧
/// doc 有实证），以「其中」缩进子行表达是子集而非并列分量。
/// 占用拆解回答「系统统计的应用缓存 > 设置页占用」：系统口径是 cacheDir
/// 整体（thumb + 引擎/系统目录数 MB），设置页只报 full（配额管的口径，
/// 见 _CacheSectionState._statusLine 注释）。
class CacheBreakdownPanel extends ConsumerWidget {
  const CacheBreakdownPanel({super.key, required this.usage});

  final CacheUsage? usage;

  static const _rowStyle = TextStyle(
    fontFamily: 'Space Mono',
    height: 1.5,
    fontFamilyFallback: AppFonts.cjkFallback,
    fontSize: 12,
    color: AppColors.muted,
  );

  /// 明细行：label 左（[indent] 缩进父项的子集行）、数值右对齐（text 色
  /// ——面板内数字是主体信息）。
  /// ⚠️ Expanded 必须是 Row 的直接子级：包进 Padding 再放进 Row，会把
  /// FlexParentData 施加到 BoxParentData 的 RenderObject 上（debug 断言 /
  /// release 类型转换抛错）。缩进的 Padding 写在 Expanded 里面。
  Widget _row(String label, String value, {double indent = 0}) => Row(
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: indent),
              child: Text(label, style: _rowStyle),
            ),
          ),
          const SizedBox(width: 8),
          Text(value, style: _rowStyle.copyWith(color: AppColors.text)),
        ],
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = usage;
    final rows = <Widget>[];
    if (u == null) {
      rows.add(Text('…', style: _rowStyle));
    } else {
      final totalAll = u.total + u.gifCount;
      final uncached = totalAll - u.cached;
      final pending = uncached - u.gifCount - u.smallExempt;
      rows.addAll([
        _row(t(ref, 'settings_cache_bd_total'), '$totalAll'),
        _row(t(ref, 'settings_cache_bd_trashed'), '${u.trashedCount}',
            indent: 10),
        _row(t(ref, 'settings_cache_bd_cached'), '${u.cached}'),
        _row(t(ref, 'settings_cache_bd_uncached'), '$uncached'),
        _row(t(ref, 'settings_cache_bd_gif'), '${u.gifCount}', indent: 10),
        _row(t(ref, 'settings_cache_bd_small'), '${u.smallExempt}',
            indent: 10),
        _row(
            t(ref, 'settings_cache_bd_pending'), '${pending < 0 ? 0 : pending}',
            indent: 10),
        const SizedBox(height: 8),
        _row(t(ref, 'settings_cache_bd_full_usage'), fmtCacheBytes(u.full)),
        _row(t(ref, 'settings_cache_bd_thumb_usage'), fmtCacheBytes(u.thumb)),
        const SizedBox(height: 6),
        Text(t(ref, 'settings_cache_bd_note'),
            style: _rowStyle.copyWith(fontSize: 11)),
      ]);
    }
    return Material(
      color: AppColors.surfaceElevated,
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        // 四周留白与 settings_screen 的 _NoteInfoPanel 同款（20 → 14 真机定稿）。
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t(ref, 'settings_cache_breakdown'),
              style: _rowStyle.copyWith(
                color: AppColors.text,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            ...rows,
          ],
        ),
      ),
    );
  }
}
