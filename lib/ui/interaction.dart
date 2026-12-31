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

  void _springTo(double target) {
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _controller.value = target;
      return;
    }
    _controller.animateWith(SpringSimulation(
      const SpringDescription(mass: 1, stiffness: 420, damping: 34),
      _controller.value,
      target,
      0,
    ));
  }

  void _pressIn() {
    if (!widget.enabled || widget.onPressed == null || _pressed) return;
    _pressed = true;
    _springTo(widget.scale);
    if (widget.haptic) HapticFeedback.selectionClick();
  }

  void _pressOut() {
    if (!_pressed) return;
    _pressed = false;
    _springTo(1);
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
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _pressIn(),
      onTapUp: (_) => _pressOut(),
      onTapCancel: _pressOut,
      onTap: widget.enabled ? widget.onPressed : null,
      child: AnimatedBuilder(
        animation: _controller,
        child: Material(
          color: Colors.transparent,
          borderRadius: widget.borderRadius,
          clipBehavior: Clip.antiAlias,
          child: widget.child,
        ),
        builder: (context, child) =>
            Transform.scale(scale: _controller.value, child: child),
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
