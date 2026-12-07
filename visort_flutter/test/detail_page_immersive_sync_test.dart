// 大图页「沉浸切换 × 系统栏动画同步」回归（2026-12-07）。
//
// 背景：进沉浸时顶栏动画立刻开始（200ms），系统栏却被 ente 原版的
// Future.delayed(200ms) 拖后——真机观感「顶栏先收完，状态栏过一会儿才收」。
// 现在：
//   ① 系统栏请求与栏动画【同帧】发出（InheritedDetailPageState.onApplyFullScreen）；
//   ② 栏位滑动时长/曲线对齐系统栏（hide 340ms / show 275ms，
//      Cubic(0.4, 0, 0.2, 1)），缩放联动（系统栏不动）仍走 ente 原 200ms；
//   ③ 过渡期冻结栏位安全区——系统栏动画开始的一刻 viewPadding 即变 0，
//      不冻结的话顶栏会在滑出途中变矮（位移是自身高度的比例，高度一变
//      整条栏跟着跳）。退场同理（显示动画开始前实时值还是 0）。
//
// 端到端用例 pump 真实 DetailPage（含 root Overlay 里的栏位树）：这次给
// 栏 Overlay 包了 冻结层，Positioned 要透过它落到 Stack 上——必须真实
// 渲染过一次（release 下 ParentData 类布局错误 = 深底黄 ⚠）。
// 宿主是 Linux：图片走 FileImage 指向不存在的路径（加载失败分支），
// 不影响栏位几何断言。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visort_flutter/core/fs/mediastore_channel.dart';
import 'package:visort_flutter/ui/ente_viewer/detail_page.dart';
import 'package:visort_flutter/ui/ente_viewer/detail_page_state.dart';
import 'package:visort_flutter/ui/ente_viewer/filmstrip.dart';

const _kStatusInset = 36.0;
const _kNavInset = 24.0;
const _kTopRowH = 56.0;
const _kTopBarH = _kStatusInset + _kTopRowH;

List<MsImageInfo> _photos(int n) => [
      for (var i = 0; i < n; i++)
        MsImageInfo(
          id: '$i',
          name: 'IMG_$i.jpg',
          size: 1024,
          mime: 'image/jpeg',
          bucketId: '1',
          dateAddedMs: 0,
          dateModifiedMs: 0,
          width: 400,
          height: 300,
        ),
    ];

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  /// 记录 SystemChrome 平台调用；visort/app 通道（reassertSystemUiFlags）
  /// 给空实现，避免未处理的 MissingPluginException。
  List<MethodCall> mockChannels() {
    final calls = <MethodCall>[];
    final messenger = binding.defaultBinaryMessenger;
    const appChannel = MethodChannel('visort/app');
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(appChannel, (call) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(appChannel, null);
    });
    return calls;
  }

  bool hidesSystemBars(List<MethodCall> calls) => calls.any(
        (c) =>
            c.method == 'SystemChrome.setEnabledSystemUIOverlays' &&
            (c.arguments as List).isEmpty,
      );

  bool showsSystemBars(List<MethodCall> calls) => calls.any(
        (c) =>
            c.method == 'SystemChrome.setEnabledSystemUIMode' &&
            c.arguments == 'SystemUiMode.edgeToEdge',
      );

  testWidgets('toggleFullScreenByUser → 落地回调同步触发，无任何延迟',
      (tester) async {
    final fullscreen = ValueNotifier(false);
    final applied = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: InheritedDetailPageState(
        enableFullScreenNotifier: fullscreen,
        isInSharedCollectionNotifier: ValueNotifier(false),
        showingThumbnailFallbackNotifier: ValueNotifier(null),
        isZoomedNotifier: ValueNotifier(false),
        pageZoomedNotifier: ValueNotifier(false),
        selectedIndexNotifier: ValueNotifier(0),
        doubleTapHandlers: {},
        zoomTransformNotifier: ValueNotifier(ZoomTransform.identity),
        pageScrollingNotifier: ValueNotifier(false),
        doubleTapIntent: DoubleTapIntentHolder(),
        // 落地实现的契约形态：同步切 notifier（DetailPage._applyImmersiveByUser）。
        onApplyFullScreen: (v) {
          applied.add(v);
          fullscreen.value = v;
        },
        child: const SizedBox.expand(),
      ),
    ));
    final state = tester.widget<InheritedDetailPageState>(
        find.byType(InheritedDetailPageState));

    // 不 pump：回调必须与点击调用栈同步（原版要等 200ms 定时器）。
    state.toggleFullScreenByUser();
    expect(applied, [true]);
    expect(fullscreen.value, isTrue, reason: '落地实现负责切 notifier');

    // 退出同样同步。
    state.toggleFullScreenByUser();
    expect(applied, [true, false]);
    expect(fullscreen.value, isFalse);
  });

  group('大图页端到端', () {
    late List<MethodCall> chromeCalls;

    /// 屏上系统栏 inset（逻辑像素；dpr=1 下物理=逻辑）。默认全 0。
    void setSystemBars(WidgetTester tester,
        {double top = 0, double bottom = 0}) {
      tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
      tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
    }

    /// 栏 Overlay 在 push 后 100ms 插入，推进过这个窗口再断言。
    Future<void> pumpViewer(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      setSystemBars(tester, top: _kStatusInset, bottom: _kNavInset);
      addTearDown(tester.view.reset);
      chromeCalls = mockChannels();
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: DetailPage(files: _photos(3), initialIndex: 0),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
    }

    /// 顶栏的滑动层（黑底栏整条的 AnimatedSlide）。
    Finder topBar() => find
        .ancestor(
            of: find.text('1 / 3'), matching: find.byType(AnimatedSlide))
        .first;

    /// 顶栏黑底容器（Padding(top: 状态栏 inset) + 56 行）——高度断言对象。
    Finder topBarBox() => find
        .ancestor(of: find.text('1 / 3'), matching: find.byType(Container))
        .first;

    /// 图片区单击的处理入口（DetailPage 页 GestureDetector.onTap 调的就是
    /// 它）。宿主上图片走「加载失败」分支、占位层不可命中，tapAt 打不到
    /// 页内 onTap，故直接调入口；手势接线不在被测范围。同步返回。
    void tapImage(WidgetTester tester) {
      tester
          .widget<InheritedDetailPageState>(find.byType(InheritedDetailPageState))
          .toggleFullScreenByUser();
    }

    testWidgets('栏 Overlay 真实渲染：冻结层不破坏 Positioned/Stack', (tester) async {
      await pumpViewer(tester);
      expect(tester.takeException(), isNull);
      expect(topBar(), findsOneWidget);
      // 稳态（未冻结）读实时 inset：顶栏高 = 状态栏 36 + 行 56。
      expect(tester.getSize(topBarBox()).height, _kTopBarH);
      // 缩略图条锚在底栏上方（底栏 64 + 导航栏 inset 24）。
      expect(tester.getRect(find.byType(Filmstrip)).bottom,
          800 - 64 - _kNavInset);
    });

    testWidgets('进沉浸：系统栏请求与栏动画同帧发出，滑动对齐系统栏',
        (tester) async {
      await pumpViewer(tester);
      tapImage(tester);
      // 不 pump：平台消息与切 notifier 同一调用栈发出（原版要等 200ms 定时器）。
      expect(hidesSystemBars(chromeCalls), isTrue,
          reason: '隐藏系统栏必须与栏动画同帧发出，不再延迟 200ms');
      await tester.pump();

      final slide = tester.widget<AnimatedSlide>(topBar());
      expect(slide.offset, const Offset(0, -1));
      expect(slide.duration, const Duration(milliseconds: 340));
      expect(slide.curve, const Cubic(0.4, 0, 0.2, 1));
    });

    testWidgets('进沉浸：系统栏 inset 归零后顶栏高度不变（安全区冻结）',
        (tester) async {
      await pumpViewer(tester);
      tapImage(tester); // 进沉浸
      // 栏已在滑出途中（340ms 的开头），仍大半在屏内。首拍只启动 ticker
      //（elapsed=0），位移从第二拍起。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 40));
      // 位移量取容器（AnimatedSlide 自身的盒子不含平移，其子级才含）。
      final before = tester.getRect(topBarBox());
      expect(before.top, lessThan(0), reason: '前置：顶栏已开始上滑');
      expect(before.bottom, greaterThan(0), reason: '前置：顶栏仍可见');

      // 系统侧：动画开始的一刻 insets 即报终态（全 0）。
      setSystemBars(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(topBarBox()).height, _kTopBarH,
          reason: '滑出途中顶栏不得因 inset 归零而变矮');
      // 位移只朝上（AnimatedSlide 比例 × 不变的高度）。
      expect(tester.getRect(topBarBox()).top, lessThan(before.top));
    });

    testWidgets('退沉浸：显示动画期间仍取冻结值，结束后回到实时值', (tester) async {
      await pumpViewer(tester);
      tapImage(tester); // 进沉浸
      await tester.pump();
      setSystemBars(tester); // 系统栏已隐藏
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      // 退沉浸：此刻系统栏显示动画尚未开始，实时 inset 仍是 0。
      chromeCalls.clear();
      tapImage(tester);
      // 不 pump：恢复系统栏同样与切 notifier 同一调用栈发出。
      expect(showsSystemBars(chromeCalls), isTrue,
          reason: '恢复系统栏与栏动画同帧发出');
      await tester.pump();
      final slide = tester.widget<AnimatedSlide>(topBar());
      expect(slide.offset, Offset.zero);
      expect(slide.duration, const Duration(milliseconds: 275));
      expect(tester.getSize(topBarBox()).height, _kTopBarH,
          reason: '退场滑动期间顶栏保持进入前高度（不先矮后高）');

      // 系统栏显示动画开始：inset 回来 → 与冻结值相同，无跳变。
      setSystemBars(tester, top: _kStatusInset, bottom: _kNavInset);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(topBarBox()).height, _kTopBarH);
      expect(tester.getRect(topBarBox()).top, 0);
    });

    testWidgets('解冻兜底：系统栏没回来（横屏 inset 合法地更小）也不会卡住',
        (tester) async {
      await pumpViewer(tester);
      tapImage(tester); // 进沉浸
      await tester.pump();
      setSystemBars(tester); // 全 0
      await tester.pump(const Duration(milliseconds: 400));
      tapImage(tester); // 退沉浸
      await tester.pump();
      // 冻结窗口（275 + 150ms）内仍是冻结值。
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getSize(topBarBox()).height, _kTopBarH);
      // 过了定时兜底 → 回到实时值（这里是 0），不会永久钉住。
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getSize(topBarBox()).height, _kTopRowH);
      expect(tester.takeException(), isNull);
    });

    testWidgets('沉浸期间转屏：冻结值作废，退沉浸按新方向的实时 inset',
        (tester) async {
      await pumpViewer(tester);
      tapImage(tester); // 进沉浸
      await tester.pump();
      setSystemBars(tester); // 系统栏已隐藏
      await tester.pump(const Duration(milliseconds: 400));

      // 转屏：竖 400×800 → 横 800×400。
      tester.view.physicalSize = const Size(800, 400);
      await tester.pump();
      await tester.pump();

      // 退沉浸：横屏下状态栏 inset 为 0，导航栏 inset 16。
      tapImage(tester);
      setSystemBars(tester, bottom: 16);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(topBarBox()).height, _kTopRowH,
          reason: '不应把竖屏的状态栏 inset 套到横屏上');
    });

    testWidgets('缩放联动（系统栏不动）：栏位保持 ente 原 200ms，不请求系统栏',
        (tester) async {
      await pumpViewer(tester);
      final state = tester.widget<InheritedDetailPageState>(
          find.byType(InheritedDetailPageState));
      chromeCalls.clear();
      state.isZoomedNotifier.value = true; // 放大 → 收栏
      await tester.pump();
      expect(chromeCalls, isEmpty, reason: '缩放联动不动系统栏');
      final slide = tester.widget<AnimatedSlide>(topBar());
      expect(slide.offset, const Offset(0, -1));
      expect(slide.duration, const Duration(milliseconds: 200));
      expect(slide.curve, Curves.easeOutCubic);
    });
  });
}
