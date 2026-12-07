// 设置页「缓存进度」ⓘ 明细面板回归（2026-12-07）。
//
// 背景：面板首版把 Expanded 包在 Padding 里（非 Flex 直接子级）——debug 是
// 断言、release 断言被剥除后类型转换抛错，真机上整个面板渲染成深底黄 ⚠
// 占位（main.dart 覆写的 ErrorWidget）。当时 analyze 与既有测试全绿，因为
// 这个面板从未被渲染过。本文件保证面板被真实 pump：
//   ① 面板单独渲染（行内容与口径）；
//   ② 从设置页端到端点开 ⓘ：按钮紧跟标题文字，面板完整落在屏内——缓存区
//      在页面底部，面板必须翻到按钮上方才不被屏底截断。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visort_flutter/core/config/models.dart';
import 'package:visort_flutter/core/i18n/i18n.dart';
import 'package:visort_flutter/features/search/search_index_service.dart';
import 'package:visort_flutter/shared/widgets/glyph_icons.dart';
import 'package:visort_flutter/ui/screens/settings_cache_breakdown.dart';
import 'package:visort_flutter/ui/screens/settings_screen.dart';

/// 搜索索引 Notifier 空壳：设置页 _MlSection.initState 会 load()（走
/// SQLite），测试里只需它不做事。
class _FakeSearchIndex extends SearchIndexService {
  @override
  SearchIndexState build() => const SearchIndexState();

  @override
  Future<void> load() async {}
}

const _kChannel = MethodChannel('visort/mediastore');

/// fullCacheStats 样本：总数 1524 + GIF 12 = 1536；已缓存 1471；未缓存 65
/// = GIF 12 + 小图 10 + 待生成 43；回收站 37 张（已计入总数）。
const CacheUsage _kUsage = (
  cached: 1471,
  total: 1524,
  smallExempt: 10,
  gifCount: 12,
  trashedCount: 37,
  full: 467 * 1024 * 1024,
  thumb: 126 * 1024 * 1024,
);

const _kStats = <String, Object>{
  'cached': 1471,
  'total': 1524,
  'smallExempt': 10,
  'gifCount': 12,
  'trashedCount': 37,
  'full': 467 * 1024 * 1024,
  'thumb': 126 * 1024 * 1024,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_kChannel, (call) async {
      switch (call.method) {
        case 'fullCacheStats':
          return _kStats;
        case 'precacheWorkState':
          return 'idle';
      }
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_kChannel, null);
  });

  Widget wrap(Widget child, {double width = 200}) => ProviderScope(
        overrides: [
          configProvider
              .overrideWith((ref) => AppConfig.defaults().copyWith(language: 'zh')),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(child: SizedBox(width: width, child: child)),
          ),
        ),
      );

  group('明细面板单独渲染', () {
    testWidgets('一项一行，口径正确，无布局异常', (tester) async {
      await tester.pumpWidget(wrap(const CacheBreakdownPanel(usage: _kUsage)));
      // 首版在此抛 Incorrect use of ParentDataWidget（Expanded 被 Padding
      // 包住）；release 下同一处是类型转换抛错 → 面板变 ⚠ 占位。
      expect(tester.takeException(), isNull);

      const labels = [
        '数量组成', '总数', '其中回收站', '已缓存', '未缓存', //
        'GIF', '小图', '待生成', '全图缓存', '缩略图缓存',
      ];
      const values = [
        '1536', '37', '1471', '65', '12', '10', '43', //
        '467 MB', '126 MB',
      ];
      for (final s in labels) {
        expect(find.text(s), findsOneWidget, reason: '缺行「$s」');
      }
      for (final s in values) {
        expect(find.text(s), findsOneWidget, reason: '缺数值「$s」');
      }
    });

    testWidgets('cached 残留旧小图 blob（算出的待生成为负）→ 显示 0 不显示负数',
        (tester) async {
      const CacheUsage usage = (
        cached: 1536, // 总数全有 blob
        total: 1524,
        smallExempt: 10,
        gifCount: 12,
        trashedCount: 0,
        full: 0,
        thumb: 0,
      );
      await tester.pumpWidget(wrap(const CacheBreakdownPanel(usage: usage)));
      expect(tester.takeException(), isNull);
      expect(find.text('待生成'), findsOneWidget);
      expect(find.text('0'), findsNWidgets(3), reason: '未缓存 / 待生成 / 其中回收站');
      expect(find.textContaining('-'), findsNothing);
    });

    testWidgets('数据未就绪（usage 为 null）→ 占位省略号', (tester) async {
      await tester
          .pumpWidget(wrap(const CacheBreakdownPanel(usage: null)));
      expect(tester.takeException(), isNull);
      expect(find.text('…'), findsOneWidget);
    });
  });

  testWidgets('设置页：ⓘ 紧跟「缓存进度」文字，点开的面板完整落在屏内（翻到按钮上方）',
      (tester) async {
    // 视口 360×560（宽同 PJZ110，高刻意压矮）：测试宿主是 Linux，
    // Platform.isAndroid 为假，「默认首页/抽屉动画/删除提醒」三行不渲染，
    // 真机高度下页面内容不足一屏、滚不动（maxScrollExtent=0）。压矮视口
    // 让页面可滚，复现真机「滚到底 → 缓存区 ⓘ 下方只剩 ~100dp」的几何。
    const screenH = 560.0;
    tester.view.physicalSize = const Size(360, screenH);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        configProvider
            .overrideWith((ref) => AppConfig.defaults().copyWith(language: 'zh')),
        searchIndexServiceProvider.overrideWith(_FakeSearchIndex.new),
      ],
      child: const MaterialApp(home: SettingsScreen()),
    ));
    await tester.pump();
    await tester.pump();

    // 滚到页面底部（缓存区是最后一组）。是否真的进入「下方放不下」由
    // 下面的前置断言把关——放得下则本用例没测到上翻，直接判失败。
    await tester.drag(find.byType(ListView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position
            .pixels,
        greaterThan(0),
        reason: '前置：页面应可滚（视口高度选取失效时在此暴露）');

    final label = find.text('缓存进度');
    final row = find.ancestor(of: label, matching: find.byType(Row)).first;
    final info = find.descendant(of: row, matching: find.byType(InfoGlyphIcon));
    final infoBox =
        find.ancestor(of: info, matching: find.byType(SizedBox)).first;
    final infoRect = tester.getRect(infoBox);
    final labelRect = tester.getRect(label);
    final countRect = tester.getRect(find.text('1471 / 1524 张'));

    // 按钮位置：标题文字右侧 6，在张数之前，与标题垂直居中。
    expect(infoRect.left, closeTo(labelRect.right + 6, 0.5),
        reason: 'ⓘ 应紧跟「缓存进度」文字（同开关行 标题 + 6 + ⓘ）');
    expect(infoRect.right, lessThan(countRect.left),
        reason: 'ⓘ 在张数之前，不占行尾');
    expect(infoRect.center.dy, closeTo(labelRect.center.dy, 0.5),
        reason: 'ⓘ 与标题文字同一行垂直居中');

    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('其中回收站'), findsOneWidget, reason: '面板应真实渲染');

    final panel = tester.getRect(find.byType(CacheBreakdownPanel));
    // 前置：本用例确实处在「下方放不下」的位置，否则下面的断言没测到上翻。
    expect(screenH - infoRect.bottom, lessThan(panel.height),
        reason: '前置：按钮下方剩余屏幕应小于面板高度');
    expect(panel.bottom, lessThanOrEqualTo(infoRect.top),
        reason: '下方放不下 → 面板翻到按钮上方，不盖住 ⓘ');
    expect(panel.top, greaterThanOrEqualTo(0), reason: '不出屏顶');
    expect(panel.bottom, lessThanOrEqualTo(screenH), reason: '不被屏底截断');
    expect(panel.left, greaterThanOrEqualTo(0));
    expect(panel.right, lessThanOrEqualTo(360));
  });
}
