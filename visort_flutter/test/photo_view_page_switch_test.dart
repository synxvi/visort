// [photo_view fork·aves 对齐] 放大态 X 贴边外拖 → recognizer arena 让位 →
// PageView 原生滚动接管（跟手翻页）测试。
//
// 用 PhotoView.customChild（显式 childSize，不依赖异步图片解码——
// 测试环境 MemoryImage 解码不完成，PhotoViewCore 不会 build）。
//
// fork 语义（PhotoViewGestureRecognizer.resolve 覆写）：
// - 图内拖动（未贴边）→ recognizer accept → 平移图片，PageView 不动。
// - X 贴边外拖 → resolve(rejected) 让位 → PageView 的 drag recognizer
//   赢 arena → 原生滚动（offset 变化）。
// - 多指抢跑防线（文件末尾一组）：贴边态首指预滑 9~18px 后加二指捏合，
//   PageView 的 slop 累加器带抢跑量先过线——fork 在非首指按下瞬间立即
//   锁定（缩放意图），同向拖动翻页的既有语义不变。

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
import 'package:visort_flutter/ui/ente_viewer/page_settle_takeover.dart';

void main() {
  Widget buildApp({
    required PageController pageController,
    PhotoViewController? controller,
    PhotoViewScaleStateController? scaleStateController,
    bool flingTakeOver = true,
    int pages = 2,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: PhotoViewGestureDetectorScope(
          axis: Axis.vertical,
          child: PageSettleTakeOver(
            controller: pageController,
            flingTakeOver: flingTakeOver,
            child: PageView(
              controller: pageController,
              children: [
                PhotoView.customChild(
                  child: const ColoredBox(color: Color(0xFF224422)),
                  childSize: const Size(1, 1),
                  controller: controller,
                  scaleStateController: scaleStateController,
                  minScale: PhotoViewComputedScale.contained,
                  maxScale: PhotoViewComputedScale.covered * 3,
                  backgroundDecoration:
                      const BoxDecoration(color: Color(0xFF111111)),
                ),
                const ColoredBox(color: Color(0xFF442222)),
                // 连翻用例追加的后续页（默认不追加，保持两页）。
                for (var i = 2; i < pages; i++)
                  ColoredBox(color: i.isEven ? const Color(0xFF224466) : const Color(0xFF442244)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 双击中心 → 放大（viewport 800×600：initial 600 → target 1500，
  /// 视觉 1500×1500，X 可移 ±350）。
  Future<void> doubleTapZoom(
    WidgetTester tester, {
    PhotoViewController? controller,
    PhotoViewScaleStateController? scaleStateController,
  }) async {
    final center = tester.getCenter(find.byType(PhotoView));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    // 300ms decelerate 双击动画。
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (controller != null && scaleStateController != null) {
      expect(scaleStateController.scaleState, PhotoViewScaleState.zoomedIn,
          reason: '双击放大未生效（前置自检）');
      expect(controller.scale, closeTo(1500, 0.5),
          reason: '双击放大 scale 前置自检');
      expect(controller.position, Offset.zero,
          reason: '中心双击 position 归零前置自检');
    }
  }

  testWidgets('放大后 X 未到边平移 → 图片平移，PageView 不动', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 拖 -200：position 0 → -200，未到 -350 边界 → 纯平移（图片动、页不动）。
    final g = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(pageController.hasClients ? pageController.offset : 0.0, 0.0,
        reason: '图内平移不应被 PageView 抢走');
    expect(controller.position.dx, closeTo(-200, 1),
        reason: '未贴边拖动应平移图片');
  });

  testWidgets('放大后 X 贴边外拖 → recognizer 让位，PageView 原生滚动', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 手势 1：平移图片到左边界（position -350，图片贴边）后松手。
    // （中途到边的手势已锁定平移——aves 同语义，本手势不翻页。）
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0)); // 总 -400：图内 -350 + 贴边溢出
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴左边界');

    // 手势 2：从贴边状态直接左拖——手势起始即「X 贴边外拖」（shouldMove
    // 自始 false，recognizer 不 accept / resolve 让位）→ PageView 的 drag
    // recognizer 赢 arena → 原生滚动（下一页从右侧滑入，offset 增大）。
    final g2 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 10; i++) {
      await g2.moveBy(const Offset(-50, 0)); // 总 -500
      await tester.pump(const Duration(milliseconds: 16));
    }
    // 断言取拖动中（让位→原生滚动的事实本身）；松手后 spring 接管
    // 快收尾，位置随时窗变化不可断言。
    final offsetDuringDrag = pageController.hasClients ? pageController.offset : 0.0;
    await g2.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag > 0, true,
        reason: '贴边外拖应让位给 PageView 原生滚动（offset > 0）');
  });

  // P0 回归：贴边外拖 15px（半 slop 过限但 shouldMove=false 不声明）→
  // 回摆 3px（单帧朝内 shouldMove=true + 累计 12px 仍过半 slop）——修复前
  // 此帧直调 acceptGesture：基类 _state=started 但 arena 未决；随后继续
  // 回摆累计朝内过 PageView slop → rival 声明获胜 → 本 recognizer 被
  // reject → didStopTrackingLastPointer 在 started 态 assert 崩溃
  // （scale.dart:847）。修复后声明走 resolve 覆写自查 → 让位，全程无异常。
  testWidgets('贴边外拖后回摆 → 让位不崩溃（P0 回归）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 平移到左边界贴边（同上一测试前置）。
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴左边界');

    // 崩溃序列：外拖 15px → 回摆 3px（触发旧崩溃帧）→ 继续回摆 40px
    // （累计朝内 25px 过 PageView slop 18 → PageView 声明获胜）。
    final g2 = await tester.startGesture(const Offset(400, 300));
    await g2.moveBy(const Offset(-5, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g2.moveBy(const Offset(-5, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g2.moveBy(const Offset(-5, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g2.moveBy(const Offset(3, 0)); // ← 修复前：直调 acceptGesture → started
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 8; i++) {
      await g2.moveBy(const Offset(5, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g2.up();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull,
        reason: '回摆场景不得触发基类状态机断言');
    expect(controller.position.dx, lessThanOrEqualTo(-348),
        reason: '让位后图片位置不得被手势残留挪动');
  });

  // 用户复现（2026-09-11）：贴边外拖让位（PageView 露出下一张跟手）→
  // 拖回 → 松手 → 再按住往回（朝内）拖——图片应恢复平移能力（让位状态
  // 不得残留到新手势序列）。修复前症状：此后怎么拖都只有翻页。
  testWidgets('让位松手后反方向拖 → 图片恢复平移', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 1) 平移到左边界贴边（position -350）。
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴左边界');

    // 2) 贴边外拖让位：PageView 接管露出下一张（offset > 0）。
    // 断言取拖动中（让位事实）；松手后 spring 快收尾位置随时窗变化。
    final g2 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 4; i++) {
      await g2.moveBy(const Offset(-30, 0)); // 总 -120
      await tester.pump(const Duration(milliseconds: 16));
    }
    final offsetAtYield = pageController.hasClients ? pageController.offset : 0.0;
    expect(offsetAtYield, greaterThan(0),
        reason: '前置自检：外拖应让位 PageView（露出下一张）');

    // 3) 按住不松手，原路拖回（PageView 回滚到 0），再松手。
    for (var i = 0; i < 4; i++) {
      await g2.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g2.up();
    await tester.pump(const Duration(milliseconds: 400)); // 弹回完成

    // 4) 新手势往右（朝内）拖：图片应平移（position 从贴边回移），
    //    而不是又一次翻页。
    final g3 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 4; i++) {
      await g3.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g3.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.position.dx, greaterThan(-340),
        reason: '让位松手后反方向拖必须恢复图片平移（position 应离开贴边）');
    expect(pageController.hasClients ? pageController.offset : 0.0, 0.0,
        reason: '朝内拖不应触发翻页');
  });

  // 用户反馈（2026-09-12）：贴边外拖稍带垂直分量就变成上下移动，翻页
  // 必须一点不抖的水平移动——根因是双轴 scope「任一轴可移即声明」，
  // Y 可移劫持了 X 主导的翻页意图。修复后主导轴判定：X 主导斜拖贴边
  // 外拖 → 让位 PageView 翻页。
  testWidgets('斜向拖动 X 主导贴边外拖 → 翻页（主导轴判定）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 平移到左边界贴边。
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴左边界');

    // 斜向拖动（X:Y = 12:4，手带垂直抖动）：X 主导 + X 贴边朝外 →
    // 不得声明 → PageView 接管滚动。
    final g2 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 10; i++) {
      await g2.moveBy(const Offset(-12, -4));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g2.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(pageController.hasClients && pageController.offset > 0, true,
        reason: 'X 主导斜向贴边外拖应翻页（offset > 0）');
  });

  // 反向回归：Y 主导斜拖 → 图片垂直平移（不得声明失败/被翻页劫持）。
  testWidgets('斜向拖动 Y 主导图内拖 → 垂直平移（主导轴判定）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 斜向拖动（X:Y = 4:12，Y 主导）：图片垂直可移 → 应声明平移，
    // 图片跟手（position.dy 变化），PageView 不滚。
    final g = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(4, 12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.position.dy, greaterThan(40),
        reason: 'Y 主导斜拖应垂直平移图片（跟手）');
    expect(pageController.hasClients ? pageController.offset : 0.0, 0.0,
        reason: 'Y 主导斜拖不应翻页');
  });

  // 用户反馈（2026-09-12）：外拖让位松手后，必须等 PageView 弹回动画
  // 完全停稳才能反向平移——体感差。期望：弹回（ballistic）中途按住
  // 反向拖即应平移图片（PageView down 即 hold 停页，arena 里我们半
  // slop 9px 先于 drag 18px 声明）。
  testWidgets('弹回动画中途反向拖 → 立即平移不等停稳', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 平移到左边界贴边。
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴左边界');

    // 外拖让位：PageView 接管露出下一张。
    final g2 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 6; i++) {
      await g2.moveBy(const Offset(-25, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g2.up();
    // 泵两帧（两拍 postFrame：第一拍挂基线、第二拍接管判定并换
    // activity 解除指针屏蔽）——真机 up→down 间隔远大于两帧。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final midOffset = pageController.hasClients ? pageController.offset : 0.0;
    expect(midOffset, greaterThan(0.0),
        reason: '前置自检：弹回应仍在进行中（offset 尚未回到 0）');

    // 弹回中途按住反向（朝内）拖：应立即平移图片。
    final g3 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 6; i++) {
      await g3.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g3.up();
    await tester.pump(const Duration(milliseconds: 150));

    expect(controller.position.dx, greaterThan(-340),
        reason: '弹回中途反向拖应立即平移图片（不等动画停稳）');
  });

  // 用户反馈（2026-09-12）：快甩翻页被吞——接管判定只看位置
  // （round(frac)=当前页 → 杀弹射弹回），必须拉三四次才翻过。修复：
  // 复刻 PageScrollPhysics._getTargetPixels 的速度判定（velocity 过
  // tolerance → 目标页 ±0.5 再 round），快甩的弹射目标是邻页 → 不接管。
  testWidgets('快甩翻页不被回弹接管吞掉', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // 快甩（fling 生成带真实时间戳的事件链，recognizer 估速可靠）：
    // 位移 -250（0.3 页，未过半页断点）速度 6000px/s——速度决定弹射
    // 目标=下一页。
    await tester.fling(
        find.byType(PageView), const Offset(-250, 0), 6000);
    // 泵两帧过两拍接管判定窗（误判会在此杀掉弹射）。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final midOffset = pageController.hasClients ? pageController.offset : 0.0;
    expect(midOffset, greaterThan(251),
        reason: '快甩弹射应朝下一页进行（offset 离开起点递增），不得被杀回');
    // 弹射完成落位第 2 页。
    await tester.pumpAndSettle();
    expect(pageController.hasClients ? pageController.offset : 0.0, 800.0,
        reason: '快甩应翻到下一页（offset = 一页宽）');
  });

  // 用户反馈（2026-09-12）：打开图片轻扫翻页失败——「露出一点点下一张
  // 图的边缘，瞬间又弹回」。根因：Android 引擎 resampling 使 move 大多
  // 为 synthesized，Scrollable 的 velocity tracker 只吃非合成事件（
  // monodrag.dart `!event.synthesized`）→ 松手 velocity 恒 0 → PageView
  // 只剩纯位置通道（50% 硬断点）→ 轻扫必弹回（真机日志实证 ballistic
  // 起步即朝当前页回）。修复：组件速度通道（含 synthesized 的完整
  // 轨迹自估速度，physics 判回当前页而速度朝邻页过阈值 → 自驱翻页）。
  // 本测试手发 synthesized move（显式时间戳）复刻真机分裂：Scrollable
  // tracker 饿死（v=0 回当前页），组件 tracker 有速 → 翻页。
  testWidgets('resampling 轻扫：physics 速度饿死 → 组件速度通道翻页', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // 轻扫：synthesized move（真机 resampling 同款），5 步 ×10px/16ms
    // ≈ 625px/s，总位移 50px（0.06 页，远未过半页断点）。全手写事件
    //（TestGesture 不暴露 pointer id，无法与之混发）。
    const pointer = 7;
    await tester.sendEventToBinding(PointerDownEvent(
      pointer: pointer,
      position: const Offset(400, 300),
      timeStamp: Duration.zero,
    ));
    await tester.pump(const Duration(milliseconds: 16));
    var t = 16;
    for (var i = 1; i <= 5; i++) {
      await tester.sendEventToBinding(PointerMoveEvent(
        pointer: pointer,
        position: Offset(400 - i * 10.0, 300),
        delta: const Offset(-10, 0),
        synthesized: true,
        timeStamp: Duration(milliseconds: t),
      ));
      t += 16;
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.sendEventToBinding(PointerUpEvent(
      pointer: pointer,
      position: const Offset(350, 300),
      timeStamp: Duration(milliseconds: t),
    ));
    // 两拍接管判定窗。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();

    expect(pageController.hasClients ? pageController.offset : 0.0, 800.0,
        reason: '轻扫（速度 625px/s、位移 0.06 页）应由速度通道翻到下一页');
  });

  // 用户反馈（2026-09-12）：速度通道引入后，放大态平移到边缘轻微外拖
  // 松手就被强制翻页——贴边外拖是精细操作（手指速度天然超阈值，位移
  // 却小），与轻扫语义不同。修复：flingTakeOver=false（放大态）关速度
  // 通道，翻页只认位置通道（拖过半页）或 physics 自身有效的弹射。
  testWidgets('放大态贴边快拖松手 → 弹回不翻页（速度通道关闭）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false, // 放大态
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 平移到左边界贴边。
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴左边界');

    // 贴边快拖（synthesized 复刻真机 resampling：physics 速度饿死）：
    // 6 步 ×10px/16ms（手指速度 625px/s > 250 阈值）——放大态速度通道
    // 关闭 → 不得翻页。
    const pointer = 7;
    await tester.sendEventToBinding(PointerDownEvent(
      pointer: pointer,
      position: const Offset(400, 300),
      timeStamp: Duration.zero,
    ));
    await tester.pump(const Duration(milliseconds: 16));
    var t = 16;
    for (var i = 1; i <= 6; i++) {
      await tester.sendEventToBinding(PointerMoveEvent(
        pointer: pointer,
        position: Offset(400 - i * 10.0, 300),
        delta: const Offset(-10, 0),
        synthesized: true,
        timeStamp: Duration(milliseconds: t),
      ));
      t += 16;
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.sendEventToBinding(PointerUpEvent(
      pointer: pointer,
      position: const Offset(340, 300),
      timeStamp: Duration(milliseconds: t),
    ));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();

    expect(pageController.hasClients ? pageController.offset : 0.0, 0.0,
        reason: '放大态贴边外拖松手应弹回当前页，不得被速度通道强制翻页');
  });

  // 过程断言（2026-09-12 用户实证「后半动画没有直接显示下一张」）：
  // 拖一半松手翻页 → 两拍接管 → 动画进行中（50ms 处）offset 必须仍在
  // 途中——瞬到 800 = 动画被瞬完。
  testWidgets('拖一半松手翻页：动画过程可见（不瞬跳）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    // 慢拖到 0.56 页（450px，过半页断点）松手——零速位置通道翻页。
    final g = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 9; i++) {
      await g.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await g.up();
    // 两拍接管窗。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final afterBeats = pageController.offset;
    // 动画进行中（首 tick dt=0 是 Ticker 语义，第二帧起 dt 递增）：
    // 再两帧（16+50ms）后 offset 必须在途中。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 50));
    final mid = pageController.offset;
    expect(mid, greaterThan(afterBeats + 5),
        reason: '动画应进行中（offset 持续增长），瞬到终点=动画瞬完');
    expect(mid, lessThan(799),
        reason: '50ms 处不应已到终点（弹簧 110 从 450 走 350px 需 ~250ms）');
    await tester.pumpAndSettle();
    expect(pageController.offset, 800.0, reason: '最终落位下一页');
  });

  // 用户实证（2026-09-12）：上滑面板偶尔多翻一页/回前一页——垂直手势
  // 松手时的水平抖动/回勾被速度通道（只采 dx）劫持成水平轻扫。修复：
  // dy 主导的手势速度通道静默。手写事件复刻：垂直大位移 + 收尾水平抖。
  testWidgets('垂直手势松手（水平抖动）→ 速度通道静默不翻页', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    // 上滑：dy -160（垂直主导），仅末步带水平回勾 dx -8（累计 < 18
    // slop 不滚 PageView；16ms/-8px ≈ -500px/s > 250 阈值——修复前
    // 速度通道劫持翻页）。harness 无垂直手势层（真机 zoomable 有，
    // 垂直 slop 先赢），此处验证组件的速度采样静默。
    const pointer = 7;
    await tester.sendEventToBinding(PointerDownEvent(
      pointer: pointer,
      position: const Offset(400, 400),
      timeStamp: Duration.zero,
    ));
    await tester.pump(const Duration(milliseconds: 16));
    var t = 16;
    final path = <Offset>[
      const Offset(400, 380), const Offset(400, 355),
      const Offset(400, 330), const Offset(400, 305),
      const Offset(400, 280), const Offset(400, 260),
      const Offset(392, 244),
    ];
    Offset prev = const Offset(400, 400);
    for (final pos in path) {
      await tester.sendEventToBinding(PointerMoveEvent(
        pointer: pointer,
        position: pos,
        delta: pos - prev,
        timeStamp: Duration(milliseconds: t),
      ));
      prev = pos;
      t += 16;
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.sendEventToBinding(PointerUpEvent(
      pointer: pointer,
      position: prev,
      timeStamp: Duration(milliseconds: t),
    ));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();

    expect(pageController.offset, 0.0,
        reason: '垂直主导手势（上滑面板）不得被水平速度通道翻页');
  });

  // ─────────────── 【多指抢跑防线】（2026-12-07）───────────────
  // 「放大后双指捏合变成翻页」回归。PageView 的 drag recognizer 在未裁决态
  // 累加【所有指针】的带符号水平位移，且不随新指按下重置（SDK monodrag
  // handleEvent）。贴边态下首指预滑 9~18px 我们不声明（单指路径被贴边挡
  // 住），二指落下后捏合，PageView 带着抢跑量先过 18px = 捏合被判成翻页。
  // 修复：非首指按下瞬间，在先指针水平净位移已超半 slop → 立即锁定（fork
  // _decideIfWeAcceptEvent 的 PointerDownEvent 分支）。

  /// 放大 + 平移到右边界（position.dx=-350）：X 贴边态——再向左拖 = 贴边
  /// 外拖，fork 单指路径不声明（多指抢跑防线的触发前提）。
  Future<void> zoomAndPanToRightEdge(
    WidgetTester tester,
    PhotoViewController controller,
    PhotoViewScaleStateController scaleStateController,
  ) async {
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);
    final g = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(-50, 0)); // 总 -400：图内 -350 + 贴边溢出
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.position.dx, lessThanOrEqualTo(-349),
        reason: '前置自检：图片应已贴右边界');
  }

  double pageOffset(PageController pageController) =>
      pageController.hasClients ? pageController.offset : 0.0;

  testWidgets('放大贴边 + 首指预滑14px + 二指捏合 → 立即锁定缩放，PageView 不动（多指抢跑回归）',
      (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false, // 与 detail_page 放大态一致（速度通道关闭）
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await zoomAndPanToRightEdge(tester, controller, scaleStateController);

    // 首指朝贴边外方向（左）预滑 14px：半 slop(9) < 14 < PageView slop(18)
    // ——修复前双方悬置，而 PageView 累加器已带 -14。
    final gA = await tester.startGesture(const Offset(400, 300));
    await gA.moveBy(const Offset(-14, 0));
    await tester.pump(const Duration(milliseconds: 16));
    expect(pageOffset(pageController), 0.0, reason: '前置自检：预滑未过 PageView slop');

    // 二指落下：防线在此刻判定（抢跑量 14 > 半 slop）→ fork 立即锁定。
    final gB = await tester.startGesture(const Offset(520, 300));
    await tester.pump(const Duration(milliseconds: 16));

    // 捏合：二指向左每步 2px。修复前 PageView 累计 -14-6=-20 于第 3 步
    // 过线翻页（间距变化仅 6px，我们的 8px 门槛未到）。
    for (var i = 0; i < 5; i++) {
      await gB.moveBy(const Offset(-2, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final offsetDuringDrag = pageOffset(pageController);
    final scaleDuringDrag = controller.scale!;
    await gA.up();
    await gB.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag, 0.0, reason: '捏合不得被 PageView 抢成翻页');
    expect(scaleDuringDrag, closeTo(1500 * 124 / 134, 1.0),
        reason: '捏合生效：间距 134→124（首指已滑至 386），1500 同比缩至 1388');
  });

  testWidgets('放大贴边 + 首指不预滑 + 二指捏合 → 8px 间距门槛先到，正常缩放不翻页',
      (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await zoomAndPanToRightEdge(tester, controller, scaleStateController);

    final gA = await tester.startGesture(const Offset(400, 300));
    final gB = await tester.startGesture(const Offset(520, 300));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 5; i++) {
      await gB.moveBy(const Offset(-2, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final offsetDuringDrag = pageOffset(pageController);
    final scaleDuringDrag = controller.scale!;
    await gA.up();
    await gB.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag, 0.0,
        reason: '无抢跑量时 fork 的 8px 间距门槛先于 PageView 18px');
    // 比例从声明帧的上一帧间距起算（基类 _initialSpan 是上一事件值），
    // 只断言方向不断言具体倍数。
    expect(scaleDuringDrag, lessThan(1500), reason: '捏合生效');
  });

  testWidgets('放大贴边 + 首指预滑3px（未过半slop）+ 二指同向拖动 → 仍让位翻页（同向拖动语义保持）',
      (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await zoomAndPanToRightEdge(tester, controller, scaleStateController);

    // 首指微滑 3px（≤ 半 slop，防线不触发）后二指落下，两指同向左拖
    //（间距不变、净位移增长）：贴边态既有语义 = PageView 翻页。
    // 步长 3px 交替：对齐真机两指事件交错粒度——单步超过 8px 间距门槛的
    // "同向拖动"在逐事件视角下就是一次捏合（既有判定，非本组主题）。
    final gA = await tester.startGesture(const Offset(400, 300));
    await gA.moveBy(const Offset(-3, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final gB = await tester.startGesture(const Offset(520, 300));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 12; i++) {
      await gA.moveBy(const Offset(-3, 0));
      await gB.moveBy(const Offset(-3, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final offsetDuringDrag = pageOffset(pageController);
    final scaleDuringDrag = controller.scale!;
    await gA.up();
    await gB.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag, greaterThan(0),
        reason: '贴边双指同向拖动 = 既有翻页语义，防线不得改变');
    expect(scaleDuringDrag, closeTo(1500, 0.5), reason: '间距不变不缩放');
  });

  testWidgets('放大贴边 + 首指预滑14px + 二指落下后同向拖动 → 已锁定缩放，不翻页（防线的行为边界）',
      (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await zoomAndPanToRightEdge(tester, controller, scaleStateController);

    // 防线的代价边界：首指已预滑过半 slop 再加二指 = 缩放意图，即便其后
    // 两指同向拖动也不再翻页（此前会翻）。
    final gA = await tester.startGesture(const Offset(400, 300));
    await gA.moveBy(const Offset(-14, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final gB = await tester.startGesture(const Offset(520, 300));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 4; i++) {
      await gA.moveBy(const Offset(-15, 0));
      await gB.moveBy(const Offset(-15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final offsetDuringDrag = pageOffset(pageController);
    await gA.up();
    await gB.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag, 0.0,
        reason: '首指预滑过半 slop 后加二指：手势归 fork，PageView 不滚');
    expect(controller.scale, closeTo(1500, 0.5), reason: '间距不变不缩放');
  });

  testWidgets('未放大 + 首指预滑14px + 二指落下后张开 → 放大生效不翻页', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // initial 态（600）：图未放大，单指路径恒不声明——首指滑 14px 同样
    // 给 PageView 留下抢跑量，二指张开（首指向左 10px）时其累计
    // -14-10=-24 过线翻页（修复前）。
    final gA = await tester.startGesture(const Offset(400, 300));
    await gA.moveBy(const Offset(-14, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final gB = await tester.startGesture(const Offset(520, 300));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 5; i++) {
      await gA.moveBy(const Offset(-2, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final offsetDuringDrag = pageOffset(pageController);
    final scaleDuringDrag = controller.scale!;
    await gA.up();
    await gB.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag, 0.0, reason: '二指张开 = 缩放意图，不得翻页');
    expect(scaleDuringDrag, closeTo(600 * 144 / 134, 1.0),
        reason: '张开生效：间距 134→144（首指已滑至 386），600 同比放大至 644.8');
  });

  testWidgets('放大贴边 + 首指外拖已让位（>18px）+ 二指加入 → 翻页继续，不异常', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await zoomAndPanToRightEdge(tester, controller, scaleStateController);

    // 首指外拖 30px：PageView 已赢（单指贴边外拖翻页，既有语义），fork
    // 已让位（_yielded）。二指此刻加入：防线不得复活 fork（handleEvent
    // 入口 _yielded 静默），PageView 继续跟手。
    final gA = await tester.startGesture(const Offset(400, 300));
    await gA.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final gB = await tester.startGesture(const Offset(520, 300));
    await tester.pump(const Duration(milliseconds: 16));
    await gB.moveBy(const Offset(-20, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final offsetDuringDrag = pageOffset(pageController);
    await gA.up();
    await gB.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(offsetDuringDrag, greaterThan(0), reason: '已让位的翻页手势不因二指加入中断');
    expect(controller.scale, closeTo(1500, 0.5));
  });

  // ─────────────── 【连翻跟手】（2026-12-07）───────────────
  // 用户反馈「翻页揭示效果快速滑动时跟不上，同一张图上搓好几次才翻过
  // 去」。三处根因（均在 PageSettleTakeOver）：
  // ① 速度估计：SDK VelocityTracker 连续段 ≥3 样本才出速度，短促搓动
  //    的 move 只有 1~2 个 → 判 0 → 弹回；
  // ② 目标页按「当前位置最近页」算、不按手势累加：上一次翻页未过半页
  //    时再搓，目标仍是同一页（手势被吞），速度没估出来还弹回原页；
  // ③ 弹簧刚度固定，不随滑动快慢/连翻节奏变化。
  // 修复：down 入样本 + 连续段首尾差分兜底；弹簧被打断时基准取被打断
  // 那次的目标页；刚度随抬手速度/连翻收紧；外加「无松手动画时直翻」
  //（最后一个 move 才刚过 slop，页面零位移、无 ballistic 可接管）与
  // 悬停兜底。下列用例全部手写 synthesized move（TestGesture 不暴露
  // pointer id / synthesized）；8ms 间隔 = 真机 120Hz resampling。

  Future<void> rawDown(WidgetTester tester, int pointer, Offset at, int t) async {
    await tester.sendEventToBinding(PointerDownEvent(
      pointer: pointer,
      position: at,
      timeStamp: Duration(milliseconds: t),
    ));
    await tester.pump(const Duration(milliseconds: 8));
  }

  Future<void> rawMove(WidgetTester tester, int pointer, Offset from, Offset to,
      int t, {int frameMs = 8}) async {
    await tester.sendEventToBinding(PointerMoveEvent(
      pointer: pointer,
      position: to,
      delta: to - from,
      synthesized: true,
      timeStamp: Duration(milliseconds: t),
    ));
    await tester.pump(Duration(milliseconds: frameMs));
  }

  /// 抬手 + 两拍接管窗（弹簧已起但未推进：Ticker 首帧 dt=0）。
  Future<void> rawUp(WidgetTester tester, int pointer, Offset at, int t) async {
    await tester.sendEventToBinding(PointerUpEvent(
      pointer: pointer,
      position: at,
      timeStamp: Duration(milliseconds: t),
    ));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
  }

  /// 一次向左的快速搓动：[moves] 步 × [step]px（默认 4×15 = 1875px/s）。
  Future<void> quickSwipe(
    WidgetTester tester, {
    required int pointer,
    required int t0,
    int moves = 4,
    double step = 15,
  }) async {
    const start = Offset(400, 300);
    await rawDown(tester, pointer, start, t0);
    var t = t0 + 8;
    var x = start.dx;
    for (var i = 0; i < moves; i++) {
      await rawMove(tester, pointer, Offset(x, start.dy), Offset(x - step, start.dy), t);
      x -= step;
      t += 8;
    }
    await rawUp(tester, pointer, Offset(x, start.dy), t);
  }

  /// 让翻页弹簧行进到未过半页处（两次搓动之间 ~90ms 的真机节奏）。
  Future<void> advanceSpringALittle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 16)); // 弹簧首帧 dt=0
    await tester.pump(const Duration(milliseconds: 60));
  }

  testWidgets('快速短搓（仅 2 个 move）→ 直翻到下一页，不弹回', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    // 2×15px：第 2 个 move 才刚过 18px slop——drag 刚 accept 就松手，页面
    // 零位移，physics 判已到位不起 ballistic。修复前：速度通道无从触发
    //（无动画可接管）→ 纹丝不动。
    await quickSwipe(tester, pointer: 7, t0: 0, moves: 2);
    expect(pageOffset(pageController), 0.0,
        reason: '前置自检：页面零位移，没有可供接管的松手动画');
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 800.0,
        reason: '短促搓动（1875px/s）= 一次轻扫，应直翻到下一页');
  });

  testWidgets('翻页未落位时再次短搓 → 目标累加到下一页，不回退', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController, pages: 4));
    await tester.pump(const Duration(milliseconds: 300));

    await quickSwipe(tester, pointer: 7, t0: 0);
    await advanceSpringALittle(tester);
    final mid = pageOffset(pageController);
    expect(mid, inInclusiveRange(100, 400),
        reason: '前置自检：翻页行进中且未过半页（按最近页算目标仍是第 1 页）');

    // 修复前：最近页 round(0.3)=0，同向再搓目标仍是第 1 页（手势被吞）；
    // 若这次搓动速度没估出来则弹回第 0 页（上一次进度全丢）。
    await quickSwipe(tester, pointer: 8, t0: 1000, moves: 2);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 1600.0,
        reason: '打断后基准取被打断那次的目标页（第 1 页）→ 再翻一页到第 2 页');
  });

  testWidgets('连搓 3 次 → 翻 3 页（每一次手势都算数）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController, pages: 5));
    await tester.pump(const Duration(milliseconds: 300));

    for (var i = 0; i < 3; i++) {
      await quickSwipe(tester, pointer: 7 + i, t0: i * 1000);
      await advanceSpringALittle(tester);
    }
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 2400.0,
        reason: '修复前只翻 1 页：页面未过半页时后续搓动目标一直是第 1 页');
  });

  testWidgets('翻页未落位时反向搓 → 撤销，回上一页', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController, pages: 4));
    await tester.pump(const Duration(milliseconds: 300));

    await quickSwipe(tester, pointer: 7, t0: 0);
    await advanceSpringALittle(tester);

    // 反向（向右）搓：基准仍是被打断那次的目标（第 1 页）→ 目标 = 第 0 页。
    await rawDown(tester, 8, const Offset(300, 300), 1000);
    for (var i = 0; i < 4; i++) {
      await rawMove(tester, 8, Offset(300.0 + i * 15, 300),
          Offset(315.0 + i * 15, 300), 1008 + i * 8);
    }
    await rawUp(tester, 8, const Offset(360, 300), 1040);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0,
        reason: '反向轻扫 = 撤销未落位的那次翻页');
  });

  testWidgets('翻页未落位时慢拖松手 → 仍按位置通道（不累加）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController, pages: 4));
    await tester.pump(const Duration(milliseconds: 300));

    await quickSwipe(tester, pointer: 7, t0: 0);
    await advanceSpringALittle(tester);

    // 慢拖（每步 120ms，抬手速度 ≈ 0）停在半页前松手：位置通道回最近页。
    final g = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(-15, 0));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0,
        reason: '连翻累加只属于速度通道；慢拖的落点由手指位置决定');
  });

  testWidgets('翻页动画中纯点击 → 回最近页（不悬停、不累加）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController, pages: 4));
    await tester.pump(const Duration(milliseconds: 300));

    await quickSwipe(tester, pointer: 7, t0: 0);
    await advanceSpringALittle(tester);

    await rawDown(tester, 8, const Offset(400, 300), 1000);
    await rawUp(tester, 8, const Offset(400, 300), 1050);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0,
        reason: '点击打断翻页 = 停下来，回最近页（审查 P2 既有语义）');
  });

  testWidgets('点按类手势不被直翻误判', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    // a. 纯点击。
    await rawDown(tester, 7, const Offset(400, 300), 0);
    await rawUp(tester, 7, const Offset(400, 300), 60);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0, reason: '纯点击不翻页');

    // b. 点击带微抖 3px（375px/s，过轻扫阈值 250 但净位移远未过 slop）。
    await rawDown(tester, 7, const Offset(400, 300), 1000);
    await rawMove(tester, 7, const Offset(400, 300), const Offset(397, 300), 1008);
    await rawUp(tester, 7, const Offset(397, 300), 1016);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0, reason: '点击微抖不翻页');

    // c. 未过 slop 的快速微动 15px（1875px/s）：原生语义是点按，直翻
    //    要求净水平位移过 slop（与 tap 严格互斥，避免双重响应）。
    await rawDown(tester, 7, const Offset(400, 300), 2000);
    await rawMove(tester, 7, const Offset(400, 300), const Offset(385, 300), 2008);
    await rawUp(tester, 7, const Offset(385, 300), 2016);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0, reason: '未过 slop 的微动保持点按语义');

    // d. 垂直滑动（上滑面板，收尾带 5px 水平抖）：dy 主导，速度通道静默。
    await rawDown(tester, 7, const Offset(400, 400), 3000);
    await rawMove(tester, 7, const Offset(400, 400), const Offset(400, 385), 3008);
    await rawMove(tester, 7, const Offset(400, 385), const Offset(400, 370), 3016);
    await rawMove(tester, 7, const Offset(400, 370), const Offset(395, 355), 3024);
    await rawUp(tester, 7, const Offset(395, 355), 3032);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0, reason: '垂直主导手势不翻页');
  });

  testWidgets('未放大态双指捏合 → 不翻页（直翻只认单指序列）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // 首指预滑 10px 后二指加入并张开（fork 多指声明 → 缩放）。
    await rawDown(tester, 7, const Offset(400, 300), 0);
    await rawMove(tester, 7, const Offset(400, 300), const Offset(390, 300), 8);
    await rawDown(tester, 8, const Offset(500, 300), 16);
    await rawMove(tester, 7, const Offset(390, 300), const Offset(380, 300), 24);
    await rawMove(tester, 8, const Offset(500, 300), const Offset(515, 300), 32);
    await rawMove(tester, 7, const Offset(380, 300), const Offset(360, 300), 40);
    await rawMove(tester, 8, const Offset(515, 300), const Offset(540, 300), 48);
    await rawUp(tester, 7, const Offset(360, 300), 56);
    await rawUp(tester, 8, const Offset(540, 300), 64);
    await tester.pumpAndSettle();

    expect(controller.scale, greaterThan(600), reason: '前置自检：捏合张开生效');
    expect(pageOffset(pageController), 0.0, reason: '多指是捏合，不得被判成轻扫翻页');
  });

  testWidgets('放大态：弹回动画中按住反向拖 → 松手回最近页，不悬停两页间', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    final controller = PhotoViewController();
    final scaleStateController = PhotoViewScaleStateController();
    await tester.pumpWidget(buildApp(
      pageController: pageController,
      controller: controller,
      scaleStateController: scaleStateController,
      flingTakeOver: false, // 与 detail_page 放大态一致
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await doubleTapZoom(tester,
        controller: controller, scaleStateController: scaleStateController);

    // 平移到左边界贴边。
    final g1 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 8; i++) {
      await g1.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await tester.pump(const Duration(milliseconds: 100));

    // 外拖让位：PageView 接管露出下一张，松手起弹回。
    final g2 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 6; i++) {
      await g2.moveBy(const Offset(-25, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g2.up();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(pageOffset(pageController), greaterThan(0),
        reason: '前置自检：弹回进行中（页面停在两页间）');

    // 弹回中途按住反向拖：fork 赢 arena（图内平移），PageView 不动、无
    // 新的松手动画。修复前页面一直悬停在两页间直到下次手势。
    final g3 = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 6; i++) {
      await g3.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g3.up();
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 0.0,
        reason: '悬停兜底：无动画的松手后应回最近页（放大态不走直翻）');
  });

  testWidgets('末页向前搓 → 不越界', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));
    pageController.jumpToPage(1);
    await tester.pump(const Duration(milliseconds: 100));

    await quickSwipe(tester, pointer: 7, t0: 1000);
    await tester.pumpAndSettle();
    expect(pageOffset(pageController), 800.0, reason: '末页外甩停在末页');
  });

  // 翻页动画随抬手速度收紧（位置通道/慢速保持基线）。进度 = 松手后
  // 150ms 走完的比例；基线弹簧（stiffness 110）理论值 63%。
  Future<double> progressAt150ms(
      WidgetTester tester, PageController c, double target, Future<void> Function() gesture) async {
    await gesture();
    final from = pageOffset(c);
    await tester.pump(const Duration(milliseconds: 16)); // 弹簧首帧 dt=0
    await tester.pump(const Duration(milliseconds: 150));
    final p = (pageOffset(c) - from) / (target - from);
    await tester.pumpAndSettle();
    expect(pageOffset(c), target, reason: '最终落位目标页');
    return p;
  }

  testWidgets('快滑（3750px/s）翻页动画：150ms 进度 > 74%', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    final p = await progressAt150ms(tester, pageController, 800, () async {
      await rawDown(tester, 7, const Offset(500, 300), 0);
      for (var i = 0; i < 4; i++) {
        await rawMove(tester, 7, Offset(500.0 - i * 30, 300),
            Offset(470.0 - i * 30, 300), 8 + i * 8);
      }
      await rawUp(tester, 7, const Offset(380, 300), 40);
    });
    expect(p, greaterThan(0.74),
        reason: '滑得越快翻页越快：快滑应明显快于基线（63%）');
  });

  testWidgets('慢速轻扫（625px/s）翻页动画：150ms 进度贴近基线', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    final p = await progressAt150ms(tester, pageController, 800, () async {
      await rawDown(tester, 7, const Offset(500, 300), 0);
      await tester.pump(const Duration(milliseconds: 8));
      for (var i = 0; i < 5; i++) {
        await rawMove(tester, 7, Offset(500.0 - i * 10, 300),
            Offset(490.0 - i * 10, 300), 16 + i * 16, frameMs: 16);
      }
      await rawUp(tester, 7, const Offset(450, 300), 96);
    });
    expect(p, inInclusiveRange(0.60, 0.70),
        reason: '慢速轻扫只比基线略快（全局加速档曾被用户判「太快」）');
  });

  testWidgets('慢拖过半页松手（位置通道）：翻页动画 = 基线手感', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pageController = PageController();
    await tester.pumpWidget(buildApp(pageController: pageController));
    await tester.pump(const Duration(milliseconds: 300));

    final p = await progressAt150ms(tester, pageController, 800, () async {
      final g = await tester.startGesture(const Offset(400, 300));
      for (var i = 0; i < 9; i++) {
        await g.moveBy(const Offset(-50, 0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await g.up();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
    });
    expect(p, inInclusiveRange(0.58, 0.68),
        reason: '位置通道不随速度收紧：单次慢速翻页手感不变');
  });
}
