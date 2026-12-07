// showSpringPopupFromAnchor 防屏底截断回归（2026-12-07）。
//
// 背景：缓存进度 ⓘ 明细面板高 ~260dp，而缓存区在设置页底部——按钮下方
// 只剩不到 100dp 屏幕，向下展开必被屏底裁掉。为此给 showSpringPopupFromAnchor
// 加了可选 anchorTopGlobalDy：下方放不下 → 翻到触发控件上方；上方也放不下
// → 贴底钳制。不给该参数 = 旧行为（其余调用方：选择器 / 选项面板不变）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visort_flutter/shared/widgets/spring_popup.dart';

const _menuKey = Key('menu');

/// 位置断言容差：路由动画 t=1.0s 时弹簧 scale ≈ 0.9999（未完全归一，既有
/// 行为），菜单边缘有 <0.1dp 的残差。
const _eps = 0.5;

void main() {
  /// 宿主：[buttonTop] 处一个 32×32 的触发按钮，点开 [menuHeight] 高、
  /// 200 宽的菜单（锚点几何与 settings_screen 的 _InfoHintButton._open
  /// 一致：菜单顶边 = 按钮底 + 4，左缘与按钮左缘对齐）。屏 800×600。
  Future<void> pumpHost(
    WidgetTester tester, {
    required double buttonTop,
    required double menuHeight,
    double? anchorTopGlobalDy,
  }) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const left = 40.0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Stack(
            children: [
              Positioned(
                left: left,
                top: buttonTop,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => showSpringPopupFromAnchor<void>(
                    context: context,
                    anchorGlobalDx: left + 16,
                    anchorGlobalDy: buttonTop + 32 + 4,
                    anchorTopGlobalDy: anchorTopGlobalDy,
                    menuLeft: left,
                    menuTop: buttonTop + 32 + 4,
                    menuWidth: 200,
                    menuBuilder: (_) => SizedBox(
                      key: _menuKey,
                      width: 200,
                      height: menuHeight,
                    ),
                  ),
                  child: const SizedBox(width: 32, height: 32),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.tap(find.byType(GestureDetector));
    await tester.pumpAndSettle();
  }

  testWidgets('下方放得下 → 原位展开（给了 anchorTopGlobalDy 也不动）',
      (tester) async {
    await pumpHost(tester,
        buttonTop: 100, menuHeight: 300, anchorTopGlobalDy: 100);
    final r = tester.getRect(find.byKey(_menuKey));
    expect(r.top, closeTo(136, _eps)); // 100 + 32 + 4
    expect(r.left, closeTo(40, _eps));
    expect(r.height, closeTo(300, _eps));
  });

  testWidgets('下方放不下 → 翻到触发按钮上方，整体在屏内', (tester) async {
    await pumpHost(tester,
        buttonTop: 450, menuHeight: 300, anchorTopGlobalDy: 450);
    // 旧几何：顶边 486，底边 786 > 600（被裁 186）。
    final r = tester.getRect(find.byKey(_menuKey));
    expect(r.top, closeTo(450 - 4 - 300, _eps),
        reason: '底边 = 按钮顶 − 4（与下方间隙对称）');
    expect(r.bottom, closeTo(446, _eps));
    expect(r.bottom, lessThanOrEqualTo(450), reason: '不盖住触发按钮');
    expect(r.top, greaterThanOrEqualTo(20));
    expect(r.height, closeTo(300, _eps), reason: '上提只改位置，不改尺寸');
  });

  testWidgets('不给 anchorTopGlobalDy → 旧行为：越出屏底也不处理',
      (tester) async {
    await pumpHost(tester, buttonTop: 450, menuHeight: 300);
    final r = tester.getRect(find.byKey(_menuKey));
    expect(r.top, closeTo(486, _eps));
    expect(r.bottom, closeTo(786, _eps),
        reason: '其余调用方（选择器/选项面板）行为不变');
  });

  testWidgets('上方也放不下（菜单比屏高）→ 贴顶边，不出屏', (tester) async {
    await pumpHost(tester,
        buttonTop: 450, menuHeight: 700, anchorTopGlobalDy: 450);
    final r = tester.getRect(find.byKey(_menuKey));
    expect(r.top, closeTo(20, _eps));
    expect(tester.takeException(), isNull);
  });
}
