// 弹簧弹窗封装 —— 对标一加浮动手环的弹性缩放效果
//
// 反编译自一加 com.coui.appcompat...MenuViewAnimatorImpl（浮动手环）：
//   response=0.5s, bounce=0.4 → stiffness≈158, dampingRatio=0.6
// 效果：弹窗从触发位置（锚点）以真实弹簧物理展开，带可见过冲回弹。
//
// 实现基于 showGeneralDialog（路由级 transition，ColorOS 不降帧），
// transitionBuilder 内用弹簧 simulation 把线性 animation 映射成弹簧曲线。
// 锚点展开：复用 home_screen_android.dart 的 Matrix4 translate·scale·translate 技巧。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:visort_flutter/core/theme/app_colors.dart';

import 'package:visort_flutter/core/theme/app_animations.dart';

/// 居中弹窗（一加 coui_center_dialog 风格）。
///
/// 反编译自一加 res/anim/coui_center_dialog_enter.xml：
///   scale 0.8→1.0（pivot 50%,50%）+ alpha 0→1，250ms，cubic(0.3,0,0.1,1)。
/// 退出：alpha-only 150ms（coui_center_dialog_exit）。
///
/// 替代默认 showDialog（其转场是平台默认 fade），用于 AlertDialog 等。
Future<T?> showCenterDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool dismissible = true,
  Color barrierColor = AppColors.scrim,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: 'dialog',
    barrierColor: barrierColor,
    transitionDuration: AppDurations.dialog,
    // 退出 150ms（一加 coui_center_dialog_exit 仅 fade）。
    // showGeneralDialog 无 reverseTransitionDuration，靠 transitionBuilder 内
    // 按 anim.status==reverse 切换行为实现快退。
    pageBuilder: (ctx, _, _) => builder(ctx),
    transitionBuilder: (ctx, anim, _, child) {
      // 进入：scale 0.8→1.0 + fade，dialogEnter 曲线
      final t = AppCurves.dialogEnter.transform(anim.value);
      final scale = 0.8 + 0.2 * t;
      // 退出（anim 1→0）：纯 alpha（一加 coui_center_dialog_exit 仅 fade）
      final isExiting = anim.status == AnimationStatus.reverse;
      final opacity = isExiting ? anim.value : t;
      return Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: Transform.scale(scale: scale, child: child),
      );
    },
  );
}

/// 弹簧弹窗（从锚点缩放展开）。
///
/// [anchor] 为弹窗在屏幕中的对齐位置（如 topLeft 表示从左上角长出来）。
/// [spring] 默认 bouncy（可见回弹）；菜单可用 gentle（轻微回弹）。
Future<T?> showSpringPopup<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Alignment anchor = Alignment.center,
  bool dismissible = true,
  String barrierLabel = 'popup',
  Color barrierColor = Colors.transparent,
  SpringDescription spring = AppSprings.bouncy,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor,
    // transitionDuration 设为弹簧 settling 上限（1.25s）。
    // 弹窗可提前交互（barrierDismissible 一旦显示即响应），不受此时长限制。
    transitionDuration: const Duration(milliseconds: 1250),
    pageBuilder: (ctx, _, _) => builder(ctx),
    transitionBuilder: (ctx, anim, _, child) {
      // fade 用 COUIEase 120ms（与缩放解耦，避免 alpha 也跟着弹簧抖）。
      final fadeT = (anim.value / 0.12).clamp(0.0, 1.0);
      final opacity = AppCurves.couiEase.transform(fadeT);
      return Opacity(
        opacity: opacity,
        child: AnimatedBuilder(
          animation: anim,
          builder: (ctx, _) {
            // 把线性 anim (0→1) 送进弹簧 simulation，取位移作为 scale。
            final sim = AppSprings.simulation(from: 0.0, to: 1.0, spring: spring);
            // anim.value 0..1 → 弹簧时间 0..1.25s（response=0.5 → 1.25s 覆盖过冲+回弹）
            final tSec = anim.value * 1.25;
            final scale = sim.x(tSec).clamp(0.0, 1.2);
            return Transform.scale(scale: scale, alignment: anchor, child: child);
          },
        ),
      );
    },
  );
}

/// 弹簧弹窗（从指定锚点坐标展开，复刻"从触发按钮位置长出来"）。
///
/// [anchorGlobalDx]/[anchorGlobalDy] = 触发按钮右下角的屏幕坐标。
/// [menuLeft]/[menuTop] = 菜单 Positioned 的 left/top（屏幕坐标）。
/// [menuWidth] = 菜单宽度（用于精确定位 Positioned）。
/// [menuBuilder] 只构建菜单内容本体（不含 Stack/Positioned），
/// 本函数负责定位 + 锚点缩放 + fade。
///
/// [anchorTopGlobalDy]（可选）= 触发控件顶边的屏幕 y，开启防屏底截断：
/// 菜单下方放不下（底边超出屏底 − 20）时改为翻到控件上方展开，上方也
/// 放不下则贴底钳制，弹簧支点仍钉在锚点上。不给 = 不处理（越出屏底的
/// 部分被裁掉）——矮菜单够用；高菜单（如缓存进度明细 ~260dp）在靠屏底
/// 的行触发时必须给，见 [_SpringAnchorScale]。
Future<T?> showSpringPopupFromAnchor<T>({
  required BuildContext context,
  required WidgetBuilder menuBuilder,
  required double anchorGlobalDx,
  required double anchorGlobalDy,
  required double menuLeft,
  required double menuTop,
  required double menuWidth,
  double? anchorTopGlobalDy,
  bool dismissible = true,
  String barrierLabel = 'popup',
  Color barrierColor = Colors.transparent,
  SpringDescription spring = AppSprings.bouncy,
}) {
  // 锚点相对菜单左上角的偏移：Transform 作用在菜单本体上（非全屏 Stack），
  // 故此偏移是"菜单内坐标系下按钮右下角的位置"。
  final dx = anchorGlobalDx - menuLeft;
  final dy = anchorGlobalDy - menuTop;

  // 用自定义 _SpringPopupRoute：override reverseTransitionDuration = 450ms,
  // 让“展开 1000ms(弹簧) / 收回 450ms”分开（showGeneralDialog 正反共用时长，做不到）。
  return Navigator.of(context, rootNavigator: true).push<T>(
    _SpringPopupRoute<T>(
      barrierDismissible: dismissible,
      barrierLabel: barrierLabel,
      barrierColor: barrierColor,
      transitionDuration: const Duration(milliseconds: 1000),
      // pageBuilder 返回全屏 Stack，菜单用 Positioned 精确定位。
      // ⚠️ 弹簧缩放必须作用在 Positioned.child（菜单本体）上，不能作用在整个 Stack
      // （Stack 左上角是屏幕 0,0，会导致锚点错位——早期 bug：从挖孔弹出）。
      pageBuilder: (ctx, anim, _) => Stack(
        children: [
          if (dismissible)
            // 底层屏障：tap / 滑动松手都收回。RawDialogRoute barrier 仅响应 tap，
            // 此处接管手势让 drag(pan) 松手也 pop（视同点击外部）。
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(ctx).maybePop(),
                onPanEnd: (_) => Navigator.of(ctx).maybePop(),
              ),
            ),
          Positioned(
            left: menuLeft,
            top: menuTop,
            width: menuWidth,
            // 缩放锚点 = 按钮右下角（菜单内坐标 dx,dy）；anim 即路由主动画。
            child: _SpringAnchorScale(
              animation: anim,
              dx: dx,
              dy: dy,
              spring: spring,
              menuTop: menuTop,
              anchorTopGlobalDy: anchorTopGlobalDy,
              child: menuBuilder(ctx),
            ),
          ),
        ],
      ),
      // transitionBuilder 只负责整体 fade（Stack 层），缩放已内联到 Positioned.child。
      transitionBuilder: (ctx, anim, _, child) {
        final fadeT = (anim.value / 0.12).clamp(0.0, 1.0);
        final opacity = AppCurves.couiEase.transform(fadeT);
        return Opacity(opacity: opacity, child: child);
      },
    ),
  );
}

/// 锚点弹簧缩放：以菜单内坐标 (dx,dy) 为支点，弹簧 scale 0→1。
/// 监听路由动画（push 0→1 / pop 1→0）。
///
/// [anchorTopGlobalDy] 非空时带防屏底截断：菜单下方放不下（底边超出屏底
/// − [_screenMargin]）→ 整体上提 [_lift]，翻到触发控件上方；上方也放不下
/// 则贴底钳制。菜单高度含折行、构建期未知，故每帧布局后按实测高度算
/// 上提量；scale 首帧为 0（不可见），第二帧起才生效，无视觉跳变。
class _SpringAnchorScale extends StatefulWidget {
  const _SpringAnchorScale({
    required this.animation,
    required this.dx,
    required this.dy,
    required this.spring,
    required this.menuTop,
    required this.anchorTopGlobalDy,
    required this.child,
  });

  final Animation<double> animation;
  final double dx;
  final double dy;
  final SpringDescription spring;
  final double menuTop;

  /// 触发控件顶边的屏幕 y；null = 不做防截断（原位）。
  final double? anchorTopGlobalDy;
  final Widget child;

  @override
  State<_SpringAnchorScale> createState() => _SpringAnchorScaleState();
}

class _SpringAnchorScaleState extends State<_SpringAnchorScale> {
  /// 菜单与屏幕上下边缘的最小间隙（与调用方水平钳制的 20 同值）。
  static const _screenMargin = 20.0;

  /// 菜单整体上提量（0 = 原位）。
  double _lift = 0;

  @override
  Widget build(BuildContext context) {
    // 每帧布局后按实测高度复核（动画期间逐帧重建；菜单内容只在打开
    // 瞬间定，收敛后 lift 不变、不再触发重建）。
    WidgetsBinding.instance.addPostFrameCallback(_resolveLift);
    return AnimatedBuilder(
      animation: widget.animation,
      builder: (ctx, _) {
        final sim = AppSprings.simulation(from: 0.0, to: 1.0, spring: widget.spring);
        final tSec = widget.animation.value * 1.0;
        final s = sim.x(tSec).clamp(0.0, 1.2);
        final lift = _lift;
        final pivotDy = widget.dy + lift;
        return Transform(
          alignment: Alignment.topLeft,
          // 以锚点缩放：T(dx,pivotDy)·S·T(-dx,-pivotDy)，再整体上提 lift
          // ——支点经上提平移仍落在锚点 (dx,dy) 上：上提后面板依旧从按钮
          // 处长出来、向上展开（T(dx,dy)·S·T(-dx,-dy) 的上提等价形）。
          transform: Matrix4.identity()
            ..translateByDouble(0, -lift, 0, 1)
            ..translateByDouble(widget.dx, pivotDy, 0, 1)
            ..scaleByDouble(s, s, 1, 1)
            ..translateByDouble(-widget.dx, -pivotDy, 0, 1),
          child: widget.child,
        );
      },
    );
  }

  void _resolveLift(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final lift = _liftFor(
      height: box.size.height,
      screenH: MediaQuery.sizeOf(context).height,
    );
    if (lift != _lift) setState(() => _lift = lift);
  }

  /// 菜单高 [height]、屏高 [screenH] 时的上提量（恒 ≥ 0）。
  double _liftFor({required double height, required double screenH}) {
    final anchorTop = widget.anchorTopGlobalDy;
    if (anchorTop == null) return 0;
    if (widget.menuTop + height + _screenMargin <= screenH) return 0; // 下方放得下
    // 翻到触发控件上方（间隙与下方的 4 对称）。
    final aboveTop = anchorTop - 4 - height;
    if (aboveTop >= _screenMargin) return widget.menuTop - aboveTop;
    // 上方也放不下（面板比屏高）：尽量贴底、不出顶边。
    final clampedTop = math.max(
      _screenMargin,
      math.min(widget.menuTop, screenH - _screenMargin - height),
    );
    return widget.menuTop - clampedTop;
  }
}

/// 弹簧弹窗路由：展开用 transitionDuration（1000ms 弹簧），收回独立 450ms。
/// showGeneralDialog / RawDialogRoute 的 reverseTransitionDuration 默认 = transitionDuration，
/// 无法分别设；此处 override getter 让收回独立缩短。
class _SpringPopupRoute<T> extends RawDialogRoute<T> {
  _SpringPopupRoute({
    required super.pageBuilder,
    super.barrierDismissible,
    super.barrierColor,
    super.barrierLabel,
    super.transitionDuration,
    super.transitionBuilder,
  });

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 450);
}
