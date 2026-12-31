import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/physics.dart';

/// Reusable press response. Press state begins on pointer-down, returns on
/// cancellation, and never consumes the gesture so sliding off cancels a tap.
class PressableSurface extends StatefulWidget {
  const PressableSurface({
    super.key,
    required this.child,
    required this.onPressed,
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
    this.scale = 0.975,
    this.haptic = false,
    this.enabled = true,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final BorderRadius borderRadius;
  final double scale;
  final bool haptic;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<PressableSurface> createState() => _PressableSurfaceState();
}

class _PressableSurfaceState extends State<PressableSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController.unbounded(vsync: this, value: 1);
  bool _pressed = false;
  bool _disableAnimations = false;
  bool _cancelledTap = false;
  int? _activePointer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  }

  void _springTo(double target, {double velocity = 0}) {
    if (!mounted) return;
    if (_disableAnimations) {
      _controller.value = target;
      return;
    }
    _controller.animateWith(SpringSimulation(
      const SpringDescription(mass: 1, stiffness: 420, damping: 34),
      _controller.value,
      target,
      velocity,
    ));
  }

  void _pressIn() {
    assert(() { debugPrint('PRESS_IN pressed=$_pressed enabled=${widget.enabled} callback=${widget.onPressed != null}'); return true; }());
    if (!widget.enabled || widget.onPressed == null || _pressed) return;
    _pressed = true;
    // Apply the tactile compression on the pointer-down frame. The release
    // still uses the spring simulation; this avoids a one-frame delay when
    // the test/device scheduler starts the ticker at the end of a frame.
    _controller.stop();
    _controller.value = widget.scale;
    setState(() {});
    if (widget.haptic) HapticFeedback.selectionClick();
  }

  void _pressOut() {
    assert(() { debugPrint('PRESS_OUT pressed=$_pressed'); return true; }());
    if (!_pressed) return;
    _pressed = false;
    _springTo(1);
    setState(() {});
  }

  void _pointerDown(PointerDownEvent event) {
    assert(() { debugPrint('POINTER_DOWN id=${event.pointer}'); return true; }());
    if (_activePointer != null || !widget.enabled || widget.onPressed == null) return;
    _activePointer = event.pointer;
    _cancelledTap = false;
    _pressIn();
  }

  void _pointerMove(PointerMoveEvent event) {
    assert(() { debugPrint('POINTER_MOVE id=${event.pointer} active=$_activePointer'); return true; }());
    if (event.pointer != _activePointer || _cancelledTap) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox) return;
    final local = renderObject.globalToLocal(event.position);
    if (!(Offset.zero & renderObject.size).contains(local)) {
      _cancelledTap = true;
      _pressOut();
    }
  }

  void _pointerFinish(int pointer) {
    assert(() { debugPrint('POINTER_FINISH id=$pointer active=$_activePointer'); return true; }());
    if (pointer != _activePointer) return;
    _pressOut();
    _activePointer = null;
  }

  @override
  void didUpdateWidget(covariant PressableSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _pressOut();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: widget.enabled && widget.onPressed != null,
    label: widget.semanticLabel,
    onTap: widget.enabled ? widget.onPressed : null,
    child: ExcludeSemantics(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: (event) => _pointerFinish(event.pointer),
        onPointerCancel: (event) => _pointerFinish(event.pointer),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: (_) { assert(() { debugPrint('GESTURE_TAP_DOWN'); return true; }()); _pressIn(); },
          onTapUp: (_) { assert(() { debugPrint('GESTURE_TAP_UP'); return true; }()); _pressOut(); },
          onTapCancel: () { assert(() { debugPrint('GESTURE_TAP_CANCEL'); return true; }()); _pressOut(); },
          onTap: () {
            if (!_cancelledTap && widget.enabled) widget.onPressed?.call();
          },
          child: AnimatedBuilder(
            animation: _controller,
            child: Material(
              color: Colors.transparent,
              borderRadius: widget.borderRadius,
              clipBehavior: Clip.antiAlias,
              child: widget.child,
            ),
            builder: (context, child) {
              assert(() { debugPrint('PRESS_BUILD pressed=$_pressed scale=${widget.scale} controller=${_controller.value}'); return true; }());
              return Transform.scale(
                key: const ValueKey('press-feedback-transform'),
                scale: _pressed ? widget.scale : _controller.value,
                child: child,
              );
            },
          ),
        ),
      ),
    ),
  );
}

/// Layout-stable placeholder used only before the first local read.
class FinanceSkeleton extends StatefulWidget {
  const FinanceSkeleton({super.key, this.height = 18, this.width});
  final double height;
  final double? width;

  @override
  State<FinanceSkeleton> createState() => _FinanceSkeletonState();
}

class _FinanceSkeletonState extends State<FinanceSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: base,
          borderRadius: BorderRadius.circular(9),
        ),
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          gradient: LinearGradient(
            begin: Alignment(-1.2 + 2.4 * _controller.value, 0),
            end: Alignment(-0.2 + 2.4 * _controller.value, 0),
            colors: [base, base.withValues(alpha: .48), base],
          ),
        ),
      ),
    );
  }
}
