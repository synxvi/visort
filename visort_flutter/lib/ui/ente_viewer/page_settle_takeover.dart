import 'package:flutter/animation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';

/// 【snap 弹簧最小微调档】原生 PageScrollPhysics spring 是 stiffness
/// 100 / ratio 1.1（过阻尼，尾巴慢）。110/1.05：比原生仅紧 5%/5%，
/// 主曲线与原生肉眼无差，只把尾巴稍收（130/1.0 档被用户判「太快」，
/// 2026-09-12）。
class SnapPageScrollPhysics extends PageScrollPhysics {
  const SnapPageScrollPhysics({super.parent});

  static final SpringDescription snapSpring =
      SpringDescription.withDampingRatio(
    mass: 0.5,
    stiffness: 110.0,
    ratio: 1.05,
  );

  @override
  SnapPageScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      SnapPageScrollPhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring => snapSpring;
}

/// 页内回弹 + 跨页 snap 的全接管：松手后的 PageView 动画（无论回弹还是
/// 翻页落位）一律换成本组件的 spring 自驱（[SnapPageScrollPhysics.snapSpring]
/// + 显式 physics 容差）。
///
/// **Why 全接管**：原生 ballistic 期间 Scrollable 会 IgnorePointer 整个
/// 视口（`ScrollPosition.shouldIgnorePointer` → `setIgnorePointer`）——
/// 动画中按住图片收不到事件 =「翻页动画没停稳前上滑看信息不生效 /
/// 反向平移无响应」。Jump/Idle activity 不屏蔽指针——自驱动画全程子树
/// 可交互。
///
/// **写入架构（勿回退到 jumpTo）**：SDK `jumpTo` 末尾无条件
/// `goBallistic(0.0)`——位置不在整页时【自建一个弹回最近页的 0 速
/// 弹簧】。逐帧 jumpTo = 每帧新生一个弹回动画与自驱对撞 =「闪烁/乱跳/
/// 瞬移」的总根源（[SPR] collide type=Ballistic 实证 2026-09-12）。
/// 正确入口是 `beginActivity(Idle)`（换 activity 不带副作用）+
/// `setPixels`（与 Flutter 内部 BallisticScrollActivity.applyMoveTo
/// 同款写入语义）。两者均 protected（自驱动画的正当需求，警告压制）。
///
/// **速度判定勿删**：接管目标必须复刻 `PageScrollPhysics._getTargetPixels`
/// 的目标页选择（velocity 过 tolerance → page±0.5 再 round）——只看
/// 位置会把快甩的弹射误判成「弹回当前页」→ 吞掉快甩翻页。速度读第二帧
/// 的 `BallisticScrollActivity.velocity`（首帧恒 0、事件时间戳测试环境
/// 失效，均不可用）。初速【不续接】：速度只决定去哪页（resampling 时代
/// 原生从未有高初速弹射，全速续接 = 一页被推完的瞬移感）。
///
/// **速度通道重建（resampling 亡羊补牢）**：Android 引擎 resampling 后
/// move 大多为 synthesized，Scrollable 的 velocity tracker 只吃
/// `!synthesized` → 松手 velocity 恒 0 → 翻页只剩纯位置通道（50% 硬
/// 断点）＝轻扫必弹回。本组件 Listener 层自估速度（含 synthesized——
/// 合成事件是唯一完整轨迹），physics 判回当前页而自估速度朝邻页过阈值
/// → 翻过去。放大态（flingTakeOver=false）关闭：贴边外拖是精细操作，
/// 手指速度天然超阈值，会误判成轻扫强制翻页。⚠️ 宿主传这个开关必须
/// 用「当前页图片是否真放大」判，不能用沉浸态标志——沉浸态有粘性
///（放大后翻到的新页图并未放大），拿它判 = 沉浸态下轻扫被关掉速度
/// 通道，只能拖过半页才翻（2026-12-07，见 detail_page
/// `pageZoomedNotifier`）。
///
/// **连翻跟手（2026-12-07 用户反馈「快速滑动翻页跟不上，同一张图上搓好
/// 几次才翻过去」）**——速度通道之上四处加固：
/// 1. **速度估计**：SDK VelocityTracker 要连续段 ≥3 样本才出速度，短促
///    搓动的 move 只有 1~2 个 → 判 0 → 弹回。down 入样本，拟合不可用时
///    按连续段首尾差分兜底（State `_velocityAtUp`）。
/// 2. **连翻累加**：目标页原取「当前位置最近页」——上一次翻页未过半页
///    时再次轻扫，目标仍是同一页（手势被吞），速度没估出来还会弹回原页
///    （进度全丢）。弹簧被打断时基准改取被打断那次的目标页：一次轻扫 =
///    翻一页，反向轻扫 = 撤销上一页。
/// 3. **弹簧自适应**：抬手越快、连翻越密 → 刚度越紧（State `_springFor`）；
///    慢速单次翻页/弹回仍是基线手感。
/// 4. **无松手动画时的收尾**（State `_settleIfIdle`）：最后一个 move 才
///    刚过 slop 的搓动，页面零位移、没有 ballistic 可接管 → 按速度直接
///    翻页；页面停在两页间又没有动画的悬停态 → 回最近页。
class PageSettleTakeOver extends StatefulWidget {
  const PageSettleTakeOver({
    super.key,
    required this.controller,
    required this.child,
    this.enabled = true,
    this.flingTakeOver = true,
  });

  final PageController controller;
  final Widget child;

  /// pop 冻结 / 手势锁定等场景关闭接管（动画交还原生）。
  final bool enabled;

  /// 速度通道（轻扫翻页）开关。放大态必须关（见 class doc）。
  final bool flingTakeOver;

  @override
  State<PageSettleTakeOver> createState() => _PageSettleTakeOverState();
}

class _PageSettleTakeOverState extends State<PageSettleTakeOver>
    with TickerProviderStateMixin {
  /// 自积分 Ticker：AnimationController 的 Ticker elapsed 在 stop/start
  /// 复用后携带进程级历史（[SPR] t=408s 实证 → 弹簧瞬间收敛 = 瞬移）；
  /// Ticker 回调 elapsed 自本次 start 起算，与历史无关。
  Ticker? _springTicker;
  double _springTarget = 0;

  /// 【悬停兜底】页面停在两页间且无任何动画的标记，松手后由
  /// `_settleIfIdle` 收尾。两个来源：① 弹簧被 down 打断后，本序列拖动过
  /// 却没产生松手动画（drag 未参战 / 刚 accept 就松手，无 ballistic）；
  /// ② 原生 ballistic 被 `_onDown` 解屏蔽杀掉（本 down 的 hit test 已
  /// 错过子树，Scrollable 不会 hold）。两拍守卫对这两种都必然不通过。
  /// 任何新弹簧启动即清除。
  bool _stranded = false;

  /// 连翻累加的基准：被打断那次翻页的目标（像素）。仅 [_stranded] 且
  /// 打断的是自驱弹簧时非空（原生 ballistic 被杀时去向不明 → null）。
  double? _interruptedPx;

  VelocityTracker? _tracker;

  /// 本指针序列是否出现过 move（原以 `_tracker != null` 代判；down 入
  /// 样本后 tracker 恒非空，改独立标志）。
  bool _hadMove = false;

  /// 最近连续段首样本 / 最近样本（事件时间戳；相邻样本间隔 >40ms 视为
  /// 断段，与 SDK VelocityTracker 的取段规则一致）：速度差分兜底与抬手
  /// 前停顿判定用（`_velocityAtUp`）。
  Duration _segStart = Duration.zero;
  Offset _segStartPos = Offset.zero;
  Duration _lastSample = Duration.zero;
  Offset _lastSamplePos = Offset.zero;

  /// 当前按着的指针数（两拍接管窗内判断用户是否仍按着）与「本序列是否
  /// 出现过多指」（多指 = 捏合，直翻不掺和）。
  int _pointersDown = 0;
  bool _multiPointer = false;

  /// 本序列首指按下位置：直翻的净水平位移判定（须过 slop 才不是点按）。
  Offset _downPos = Offset.zero;

  /// spring 被按下中断的标记（2026-09-13 审查 P2）：中断后若本指针序列是
  /// 纯点击（无 move 样本 → drag recognizer 未参战、tap 赢 arena，原生不
  /// 产生 ballistic），_scheduleTakeOver 两拍守卫不通过 = 页面停在两页之间
  /// 无任何恢复路径——up/cancel 时就地起回最近页的弹簧补上这条路。
  bool _springInterrupted = false;

  /// 回最近页恢复（审查 P2）：spring 中断后无 ballistic 兜底的序列终点。
  void _recoverToNearestPage() {
    if (!mounted || !widget.enabled) return;
    final ctrl = widget.controller;
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    final vp = pos.viewportDimension;
    if (vp <= 0) return;
    var page = (pos.pixels / vp).roundToDouble();
    final maxPage = pos.maxScrollExtent / vp;
    if (page < 0) page = 0;
    if (page > maxPage) page = maxPage;
    if ((page * vp - pos.pixels).abs() >= 0.5) {
      _springTo(page * vp);
    }
  }

  /// 抬手速度（goBallistic 语义：-dx），含 synthesized 的完整轨迹估计
  /// ——physics 速度通道（只吃非合成事件）失效时的替代源。
  double _dragVelocity = 0;

  /// 轻扫翻页阈值（px/s）：kMinFlingVelocity(175) 上方留余量防误翻。
  /// 速度通道与无动画直翻（`_settleIfIdle`）共用同一阈值——同一个手势
  /// 不因「松手时页面有没有动画」而翻/不翻不一致。
  static const double _kFlingTakeOver = 250;

  /// 快滑档速度上限（px/s）：弹簧刚度到此封顶（`_springFor`）。
  static const double _kFastSwipe = 3000;

  /// 手指停顿判定：相邻样本/抬手前超此间隔视为已停（SDK VelocityTracker
  /// 同值 `_assumePointerMoveStoppedMilliseconds`）。
  static const Duration _kMoveStopped = Duration(milliseconds: 40);

  /// 抬手速度估计（完整 Offset，主导轴过滤在调用处）：
  /// 1. 抬手前手指已停（末样本 → up 超 40ms）→ 无速度。SDK 用真实时钟判
  ///    同一件事（`getVelocityEstimate` 首行），但 jank 时真实时钟会把
  ///    连贯的滑动误判成「停顿」→ 饿死速度通道；事件时间戳只随手势本身。
  /// 2. SDK 二次拟合（连续段 ≥3 样本）= 末速度，优先。
  /// 3. 拟合不可用（短促搓动只有 1~2 个 move、样本共线、真实时钟误判）
  ///    → 最近连续段首尾差分兜底：段平均速度，判「是否轻扫」足够。
  Offset _velocityAtUp(PointerUpEvent up) {
    if (up.timeStamp - _lastSample > _kMoveStopped) return Offset.zero;
    final est = _tracker?.getVelocityEstimate();
    if (est == null) return Offset.zero;
    if (est.pixelsPerSecond != Offset.zero) return est.pixelsPerSecond;
    if (!_hadMove) return Offset.zero;
    final dtUs = (_lastSample - _segStart).inMicroseconds;
    if (dtUs <= 0) return Offset.zero;
    return (_lastSamplePos - _segStartPos) * (1e6 / dtUs);
  }

  /// 落位弹簧（速度/节奏自适应）：基线 = [SnapPageScrollPhysics.snapSpring]
  ///（stiffness 110——单次慢速翻页、页内弹回手感不变；全局加速档
  ///（130/1.0）曾被用户判「太快」）。抬手越快越紧（[_kFlingTakeOver] →
  /// [_kFastSwipe] 线性 110 → 220），连翻（上一次未落位即再滑）再 +70。
  /// 过冲比不变（1.05 无过冲），只缩时间尺度：耗时 ∝ 1/√stiffness，
  /// 290 档 ≈ 基线 62%。
  static SpringDescription _springFor({
    required double speed,
    required bool chained,
  }) {
    if (speed <= _kFlingTakeOver && !chained) {
      return SnapPageScrollPhysics.snapSpring;
    }
    final t = ((speed - _kFlingTakeOver) / (_kFastSwipe - _kFlingTakeOver))
        .clamp(0.0, 1.0)
        .toDouble();
    return SpringDescription.withDampingRatio(
      mass: 0.5,
      stiffness: 110.0 + 110.0 * t + (chained ? 70.0 : 0.0),
      ratio: 1.05,
    );
  }

  /// 活动是否为松手后的 ballistic（接管前提；drag/hold/idle 均不是）。
  /// activity 是 protected（自驱动画的正当需求，警告压制）。
  bool _isBallistic(ScrollPosition pos) {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    return pos.activity is BallisticScrollActivity;
  }

  _BallisticInfo? _ballisticInfo(ScrollPosition pos) {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    final activity = pos.activity;
    if (activity is! BallisticScrollActivity) return null;
    final v = activity.velocity;
    final tol = pos.physics.toleranceFor(pos).velocity;
    if (v.abs() <= tol) return null; // v≈0：physics 走纯位置通道
    final vp = pos.viewportDimension;
    var page = pos.pixels / vp;
    page += v > 0 ? 0.5 : -0.5;
    // 朝回弹（朝当前页）时目标==当前页 → physics 在弹回（我们接管）。
    if (page.roundToDouble() == (pos.pixels / vp).roundToDouble()) {
      return null;
    }
    return _BallisticInfo(velocity: v);
  }

  /// 松手后两拍接管。`interruptedPx` 非空 = 本序列的 down 打断了一次未
  /// 落位的翻页，值为那次翻页的目标像素（连翻累加的基准页）。
  void _scheduleTakeOver({double? interruptedPx}) {
    // postFrame 第一拍：等 PageView 自身 ballistic 启动（drag.end →
    // goBallistic 同帧晚于本 up）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.enabled) return;
      final ctrl = widget.controller;
      if (!ctrl.hasClients) return;
      final pos = ctrl.position;
      // ⚠️ 守卫必须是 activity 类型级：isScrollingNotifier 对用户 drag
      // 同样为 true——只查它会把「两拍窗口内的新拖动」误判成可接管 →
      // spring 抢走 drag 锁死页面（[TSO] 实证）。只有 Ballistic（松手后
      // 的无人动画）才允许接管。
      if (!_isBallistic(pos)) {
        // 无松手动画（直翻/悬停兜底在 _settleIfIdle）/ 两拍窗口内用户
        // 已 down（_onDown 已解屏蔽）——后者指针仍按着，_settleIfIdle
        // 自会跳过。
        _settleIfIdle();
        return;
      }
      // 松手动画已起：本序列交接管逻辑，悬停兜底不再需要。
      _stranded = false;
      _interruptedPx = null;
      // postFrame 第二拍：ballistic 已 tick 一帧，velocity 可读。
      WidgetsBinding.instance.addPostFrameCallback((__) {
        if (!mounted || !widget.enabled) return;
        if (!ctrl.hasClients) return;
        final pos2 = ctrl.position;
        if (!_isBallistic(pos2)) return; // 两拍间用户已 down：交还
        final vp = pos2.viewportDimension;
        if (vp <= 0) return;
        final fling = _ballisticInfo(pos2);
        final settlePage = (pos2.pixels / vp).roundToDouble();
        final maxPage = pos2.maxScrollExtent / vp;
        // 【连翻累加】基准页：弹簧被打断 → 被打断那次的去向（页面还停在
        // 两页间，按最近页算会把这次手势吞掉，见 class doc）；否则最近页。
        final basePage =
            interruptedPx != null ? interruptedPx / vp : settlePage;
        var targetPage = settlePage;
        if (fling != null) {
          // physics 去邻页：同目标接管（保可交互）。初速不续接（见
          // class doc——速度只决定去哪页）。
          targetPage = fling.velocity > 0 ? basePage + 1 : basePage - 1;
        } else if (widget.flingTakeOver) {
          // 速度通道：physics 判回当前页（其 velocity 被 resampling 饿死），
          // 自估速度过阈值 → 翻邻页（轻扫语义）。
          if (_dragVelocity > _kFlingTakeOver) {
            targetPage = basePage + 1;
          } else if (_dragVelocity < -_kFlingTakeOver) {
            targetPage = basePage - 1;
          }
        }
        if (targetPage < 0 || targetPage > maxPage) {
          targetPage = settlePage; // 首/末页外甩：回最近页
        }
        if ((targetPage * vp - pos2.pixels).abs() < 0.5) return;
        // 弹簧速度：越位（速度通道 / physics 弹射）才随抬手速度收紧，
        // 位置通道（慢拖过半页）保持基线。fling 取两侧较大者（测试环境
        // 事件时间戳不可靠时自估值可能为 0）。
        final overTake =
            fling != null || _dragVelocity.abs() > _kFlingTakeOver;
        var speed = _dragVelocity.abs();
        if (fling != null && fling.velocity.abs() > speed) {
          speed = fling.velocity.abs();
        }
        _springTo(targetPage * vp,
            speed: overTake ? speed : 0,
            chained: interruptedPx != null && overTake);
      });
    });
  }

  /// 【无松手动画时的收尾】两拍守卫不通过 = 本次松手没有产生任何滚动
  /// 动画（页面静止，activity 为 Hold/Idle）。两条出口：
  ///
  /// 1. **直翻**（连翻跟手 2026-12-07）：快速搓动位移小——最后一个 move
  ///    才刚过 slop（drag accept 后再无 move，页面零位移，physics 判已
  ///    到位 → 无 ballistic）。手势本身与能翻页的轻扫毫无差别，只是
  ///    没有动画可供接管：速度过 [_kFlingTakeOver] → 直接弹簧翻页，
  ///    一次手势 = 一页。与点按严格互斥：要求净水平位移过 slop
  ///    （drag 已参战，tap 已被 cancel——否则双重响应）、单指序列
  ///    （多指是捏合，翻页不掺和）。
  /// 2. **悬停兜底**：页面停在两页间且没有动画（弹簧被 down 打断，或
  ///    原生 ballistic 被解屏蔽杀掉），这类没有动画的松手会让它一直
  ///    悬停到下次手势。不满足 1 → 回最近页，与纯点击同一出口（放大态
  ///    速度通道关闭亦然）。
  void _settleIfIdle() {
    if (_pointersDown > 0) return; // 仍按着：留待本序列松手后再判
    if (_springTicker != null) return; // 动画在跑
    if (!mounted || !widget.enabled) return;
    final ctrl = widget.controller;
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    // 只认「静止」：Hold（drag 未参战）/ Idle（physics 判已到位）。其余
    // activity（条驱动 Driven 等）各有主人，不抢。
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    final act = pos.activity;
    if (act is! HoldScrollActivity && act is! IdleScrollActivity) return;
    final vp = pos.viewportDimension;
    if (vp <= 0) return;
    final stranded = _stranded;
    final interruptedPx = _interruptedPx;
    _stranded = false; // 取出即消费（残留 = 下次松手被误当悬停）
    _interruptedPx = null;
    final v = _dragVelocity;
    final singleFling = widget.flingTakeOver &&
        !_multiPointer &&
        v.abs() > _kFlingTakeOver &&
        (_lastSamplePos.dx - _downPos.dx).abs() > kTouchSlop;
    if (singleFling) {
      // 基准：弹簧被打断 → 被打断那次的去向（同向即累加）；否则最近页。
      final basePx = interruptedPx ?? (pos.pixels / vp).roundToDouble() * vp;
      var target = basePx + v.sign * vp;
      if (target < 0 || target > pos.maxScrollExtent) target = basePx;
      if ((target - pos.pixels).abs() < 0.5) return;
      _springTo(target, speed: v.abs(), chained: interruptedPx != null);
      return;
    }
    if (stranded) _recoverToNearestPage();
  }

  /// spring 自驱到目标像素（零初速：弹簧从当前位置从容拉过去）。
  /// [speed] = 触发本次翻页的抬手速度（px/s，位置通道传 0）、[chained] =
  /// 连翻——二者决定弹簧刚度（[_springFor]）。
  void _springTo(double target, {double speed = 0, bool chained = false}) {
    final ctrl = widget.controller;
    // 无 clients 早退（2026-09-13 审查 P3）：旧写法 from 有 hasClients 兜底
    // 分支，但后续仍裸取 ctrl.position → 兜底形同虚设（StateError）。
    if (!ctrl.hasClients) return;
    // 新弹簧一起页面即有去向，悬停兜底失效。
    _stranded = false;
    _interruptedPx = null;
    final from = ctrl.position.pixels;
    final sim = ScrollSpringSimulation(
      _springFor(speed: speed, chained: chained),
      from,
      target,
      0,
      // ⚠️ tolerance 必须显式：默认 Tolerance()（0.001）让 isDone 永不
      // true → Ticker 永生 → 与后续动画逐帧互写（「乱跳后落位」实证）。
      tolerance: ctrl.hasClients
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          ? ctrl.position.physics.toleranceFor(ctrl.position)
          : const Tolerance(velocity: 800, distance: 0.5),
    );
    _springTarget = target;
    // beginActivity 换 activity（解除 IgnorePointer）；jumpTo 会
    // goBallistic(0) 自建弹回弹簧（见 class doc 写入架构段）。
    // _FreeScrollActivity：isScrolling=true 满足 setPixels 断言 +
    // shouldIgnorePointer=false 保动画中可交互。
    final dynamic dynPos = ctrl.position; // 运行时 implements delegate
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    dynPos.beginActivity(
        _FreeScrollActivity(dynPos as ScrollActivityDelegate));
    _stopSpring();
    _springTicker = createTicker((Duration elapsed) {
      final dt = elapsed.inMicroseconds / 1e6;
      if (!ctrl.hasClients) {
        _stopSpring();
        return;
      }
      // 【pop 冻结自停】（2026-09-14 审查 P2）：无指针 pop（返回键/手势导
      // 航）走 detail 的 beginActivity(IdleScrollActivity)——不落进下方
      // Ballistic/Driven 对撞表，弹簧继续 setPixels 会撞 SDK
      // assert(activity!.isScrolling)（debug 红屏）并在 pop 淡出中续写像
      // 素（release 下 sel/页错位、Hero flight 降级）。enabled 含 !_popping
      // ——冻结即自停，pop 场景像素冻结优先。
      if (!widget.enabled) {
        _stopSpring();
        return;
      }
      // 【对撞防御】activity 已被其它动画/手势接管 → spring 让位自停，杜绝
      // 互写。三类让位源：Ballistic（原生 fling）/ Driven（条驱动
      // animateToPage）/ **Idle（2026-09-15 闪图根因修复）**——
      // jumpToPage（条轻扫跟手硬跳，detail _onThumbCenterChanged）落地后
      // activity 恒为 Idle：旧表只认前两种，弹簧不知被跳页打断、ticker
      // 继续朝旧 target setPixels = 主图「新页↔旧 target 页」每档来回闪
      // （真机 probe.log 实证：cross i=N→opc N→2ms 后 opc idx=旧页+sel 被
      // onPageChanged 写回旧页，pick/attach 涟漪齐发，弹簧 sim 收敛 ~300ms
      // 后自愈）。自无误伤：弹簧运行期 activity 是自设的 _FreeScrollActivity
      // （非 Idle），收敛终点归位 Idle 发生在 _stopSpring 之后同帧。
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      final act = ctrl.position.activity;
      if (act is BallisticScrollActivity ||
          act is DrivenScrollActivity ||
          act is IdleScrollActivity) {
        _stopSpring();
        return;
      }
      final x = sim.x(dt);
      // 【收敛判定用距离不用 isDone】：速度容差在过阻尼尾巴要 1s+ 才
      // 满足 → Ticker 永生；距离 0.5px 视觉无差且 ~300ms 必达。
      if ((x - _springTarget).abs() < 0.5) {
        _writePixels(_springTarget);
        _stopSpring();
        // 归位 Idle（静止语义；setPixels 断言只在写入瞬间要求 scrolling）。
        final dynamic dynPos = ctrl.position;
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        dynPos.beginActivity(IdleScrollActivity(dynPos as ScrollActivityDelegate));
        return;
      }
      _writePixels(x);
    })
      ..start();
  }

  void _stopSpring() {
    _springTicker?.stop();
    _springTicker?.dispose();
    _springTicker = null;
  }

  /// 逐帧位置写入（与 Flutter 内部 BallisticScrollActivity.applyMoveTo
  /// 同款 setPixels 语义：含 boundary 修正 + listener 通知；jumpTo 的
  /// goBallistic(0) 副作用见 class doc）。setPixels protected——自驱
  /// 动画的正当入口，警告压制。
  void _writePixels(double value) {
    final ctrl = widget.controller;
    if (!ctrl.hasClients) return;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ctrl.position.setPixels(value);
  }

  /// 按住处理：spring 动画中 → 立即停（停在当前位置交给用户——子树
  /// 可交互，上滑详情/反向拖/翻页立即生效）。原生 ballistic 还在的极限
  /// 场景（用户快于第二拍）→ 立即杀掉解屏蔽：本 down 序列的 hit test
  /// 已错过子树，下个手势起完全恢复。
  void _onDown(PointerDownEvent e) {
    // 新指针序列：速度基线重置。down 入样本——短促搓动的 move 仅 1~2
    // 个，加上 down 才够 VelocityTracker 的 3 样本门槛（差分兜底的段首
    // 同此）。
    _tracker = VelocityTracker.withKind(e.kind)
      ..addPosition(e.timeStamp, e.position);
    _hadMove = false;
    _segStart = _lastSample = e.timeStamp;
    _segStartPos = _lastSamplePos = e.position;
    if (_pointersDown == 0) {
      _multiPointer = false; // 新序列
      _downPos = e.position;
    } else {
      _multiPointer = true;
    }
    _pointersDown++;
    if (_springTicker != null) {
      _springInterrupted = true;
      // 被打断那次翻页的去向：连翻累加的基准 / 悬停兜底的基准。
      _stranded = true;
      _interruptedPx = _springTarget;
    }
    _stopSpring();
    final ctrl = widget.controller;
    if (ctrl.hasClients && _isBallistic(ctrl.position)) {
      final dynamic dynPos = ctrl.position;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      dynPos.beginActivity(IdleScrollActivity(dynPos as ScrollActivityDelegate));
      // 本 down 的 hit test 已错过子树（视口仍被 IgnorePointer 屏蔽）：
      // Scrollable 未 hold、之后的手势事件到不了它——本序列若没触发下方
      // 直翻，页面就悬停在两页间。标记待松手后兜底。
      _stranded = true;
      _interruptedPx = null;
    }
  }

  @override
  void dispose() {
    _stopSpring();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Listener 在 PageView 外层，不受其 IgnorePointer 影响。
    return Listener(
      onPointerDown: _onDown,
      // 速度采样【含 synthesized】（与 Scrollable tracker 取舍相反）：
      // resampling 下合成 move 是唯一完整轨迹，滤掉即饿死速度通道。
      onPointerMove: (e) {
        _hadMove = true;
        _tracker ??= VelocityTracker.withKind(e.kind);
        _tracker!.addPosition(e.timeStamp, e.position);
        // 与上一样本间隔超停顿阈值（按下停顿后起步/中途停顿）→ 重开段
        //（SDK VelocityTracker 取段同规则，拟合/差分看到的段一致）。
        if (e.timeStamp - _lastSample > _kMoveStopped) {
          _segStart = e.timeStamp;
          _segStartPos = e.position;
        }
        _lastSample = e.timeStamp;
        _lastSamplePos = e.position;
      },
      onPointerUp: (e) {
        if (_pointersDown > 0) _pointersDown--;
        final hadMoves = _hadMove;
        final v = _velocityAtUp(e);
        _tracker = null;
        // 主导轴过滤：垂直手势（上滑面板/下滑关闭）松手动量含水平抖动/
        // 回勾，只看 dx 会把垂直意图劫持成水平轻扫（「上滑面板多翻一页/
        // 回前一页」实证）。dy 主导时速度通道静默。
        final dx = v.dx;
        final dy = v.dy;
        _dragVelocity = dy.abs() <= dx.abs() ? -dx : 0.0;
        // 被打断翻页的目标像素（连翻累加基准）。纯点击路径的同步回最近
        // 页会经 _springTo 改写目标，故先取出。
        final interruptedPx =
            _springInterrupted && hadMoves ? _interruptedPx : null;
        _scheduleTakeOver(interruptedPx: interruptedPx);
        // 【中断恢复】（审查 P2）：spring 期间按下且本序列纯点击——drag
        // recognizer 被 reject 无 ballistic，上面两拍守卫必然不通过，就地
        // 回最近页。拖动过的序列交还原生 ballistic 链（takeOver 正常接管；
        // 无松手动画的直翻/悬停兜底在两拍后的 _settleIfIdle）。
        final wasInterrupted = _springInterrupted;
        _springInterrupted = false;
        if (wasInterrupted && !hadMoves) _recoverToNearestPage();
      },
      onPointerCancel: (_) {
        if (_pointersDown > 0) _pointersDown--;
        _tracker = null;
        _hadMove = false;
        _dragVelocity = 0;
        // 系统打断（通知栏下拉等）：无后续事件也无 ballistic，spring 在跑
        // 或被中断过都同样回最近页（旧链 _stopSpring 后悬停两页间同族缺陷）。
        final wasSpringing = _springTicker != null ||
            _springInterrupted ||
            _stranded;
        _springInterrupted = false;
        _stranded = false;
        _interruptedPx = null;
        _stopSpring();
        if (wasSpringing) _recoverToNearestPage();
      },
      child: widget.child,
    );
  }
}

class _BallisticInfo {
  const _BallisticInfo({required this.velocity});
  final double velocity;
}

/// 自由活动：isScrolling=true（setPixels 的断言要求）但
/// shouldIgnorePointer=false（动画中子树可交互——本组件的存在意义）。
class _FreeScrollActivity extends ScrollActivity {
  _FreeScrollActivity(super.delegate);

  @override
  bool get shouldIgnorePointer => false;

  @override
  bool get isScrolling => true;

  @override
  double get velocity => 0.0;
}
