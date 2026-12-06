import 'package:flutter/material.dart';

import 'theme.dart';

/// The small set of controls that give EIDOS its quiet look on both
/// platforms. Nothing here draws a ripple, a highlight box or a selection
/// pill: selection is a colour change and a small dot, and every motion
/// animates only transform and opacity with one ease.

/// Press feedback without ripples: a gentle scale.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.97,
    this.label,
    this.selected,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final String? label;
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: enabled,
      label: widget.label,
      selected: widget.selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: _down ? widget.scale : 1,
          duration: kQuick,
          curve: kEase,
          child: AnimatedOpacity(opacity: _down ? 0.75 : 1, duration: kQuick, curve: kEase, child: widget.child),
        ),
      ),
    );
  }
}

/// The selection mark: a small dot that grows in.
class Dot extends StatelessWidget {
  const Dot({super.key, required this.on, this.size = 5, this.color});
  final bool on;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: on ? 1 : 0,
        duration: kCalm,
        curve: kEase,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color ?? Theme.of(context).colorScheme.primary, shape: BoxShape.circle),
        ),
      );
}

/// Text tabs: the selected one is brighter, with a small dot beneath.
class DotTabs extends StatelessWidget {
  const DotTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
    this.keyPrefix,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final EdgeInsets padding;
  final String? keyPrefix;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(children: [
        for (var i = 0; i < labels.length; i++)
          Padding(
            padding: EdgeInsets.only(right: i == labels.length - 1 ? 0 : 22),
            child: Builder(
              builder: (itemContext) => Pressable(
              key: keyPrefix == null ? null : Key('$keyPrefix-${labels[i]}'),
              label: labels[i],
              selected: i == selected,
              onTap: () {
                onChanged(i);
                // Bring the chosen tab fully into view when the row scrolls.
                Scrollable.ensureVisible(itemContext, alignment: 0.5, duration: kCalm, curve: kEase);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  AnimatedDefaultTextStyle(
                    duration: kCalm,
                    curve: kEase,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: i == selected ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.75),
                    ),
                    child: Text(labels[i]),
                  ),
                  const SizedBox(height: 6),
                  Dot(on: i == selected),
                ]),
              ),
            ),
            ),
          ),
      ]),
    );
  }
}

/// One option: a dot that appears beside the label when selected.
class DotChip extends StatelessWidget {
  const DotChip({super.key, required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Pressable(
      label: label,
      selected: on,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Dot(on: on, size: 6),
          const SizedBox(width: 7),
          AnimatedDefaultTextStyle(
            duration: kCalm,
            curve: kEase,
            style: TextStyle(fontSize: 15, fontWeight: on ? FontWeight.w600 : FontWeight.w500, color: on ? cs.primary : cs.onSurfaceVariant),
            child: Text(label),
          ),
        ]),
      ),
    );
  }
}

/// A set of [DotChip]s. With [allowNone], tapping the selected one clears it.
class DotChoice<T> extends StatelessWidget {
  const DotChoice({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.labelOf,
    this.allowNone = false,
  });

  final List<T> options;
  final T? selected;
  final ValueChanged<T?> onChanged;
  final String Function(T value)? labelOf;
  final bool allowNone;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 18, runSpacing: 2, children: [
        for (final o in options)
          DotChip(
            label: labelOf?.call(o) ?? '$o',
            on: o == selected,
            onTap: () => onChanged(allowNone && o == selected ? null : o),
          ),
      ]);
}

/// A switch-like on/off option drawn as a [DotChip].
class DotToggle extends StatelessWidget {
  const DotToggle({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => DotChip(label: label, on: value, onTap: () => onChanged(!value));
}

/// A round check. It fills at once, then reports the change a moment later,
/// so the list can move the item after the animation has played.
class RoundCheck extends StatefulWidget {
  const RoundCheck({super.key, required this.value, required this.onChanged, this.size = 22, this.label});
  final bool value;
  final ValueChanged<bool> onChanged;
  final double size;
  final String? label;

  @override
  State<RoundCheck> createState() => _RoundCheckState();
}

class _RoundCheckState extends State<RoundCheck> {
  late bool _v = widget.value;

  @override
  void didUpdateWidget(covariant RoundCheck old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _v = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      checked: _v,
      label: widget.label,
      child: Pressable(
        scale: 0.88,
        onTap: () {
          setState(() => _v = !_v);
          final next = _v;
          Future<void>.delayed(const Duration(milliseconds: 240), () => widget.onChanged(next));
        },
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: AnimatedContainer(
              duration: kCalm,
              curve: kEase,
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _v ? cs.primary : Colors.transparent,
                border: Border.all(color: _v ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.8), width: 1.6),
              ),
              child: AnimatedOpacity(
                opacity: _v ? 1 : 0,
                duration: kQuick,
                child: Icon(Icons.check_rounded, size: widget.size * 0.64, color: cs.onPrimary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A list row without ripples or selected fills.
class QuietTile extends StatelessWidget {
  const QuietTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.subtitleColor,
    this.titleStyle,
    this.dense = false,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? subtitleColor;
  final TextStyle? titleStyle;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Pressable(
      scale: 0.985,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: EdgeInsets.fromLTRB(leading == null ? 20 : 8, dense ? 6 : 10, trailing == null ? 20 : 8, dense ? 6 : 10),
        child: Row(children: [
          if (leading != null)
            SizedBox(width: 48, child: Center(child: IconTheme.merge(data: IconThemeData(color: cs.onSurfaceVariant, size: 21), child: leading!))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle ?? const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, height: 1.3),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: subtitleColor ?? cs.onSurfaceVariant, height: 1.35),
                  ),
                ),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// Section heading: small, muted, with an optional text action.
class QuietHeader extends StatelessWidget {
  const QuietHeader(this.text, {super.key, this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 6),
      child: Row(children: [
        Expanded(child: Text(text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
        if (action != null)
          Pressable(
            onTap: onAction,
            label: action,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(action!, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cs.primary)),
            ),
          ),
      ]),
    );
  }
}

/// Thin progress line in brass.
class QuietProgress extends StatelessWidget {
  const QuietProgress({super.key, required this.value});
  final double value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 4,
        width: double.infinity,
        child: Stack(children: [
          Positioned.fill(child: ColoredBox(color: cs.surfaceContainerHighest)),
          TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0, 1).toDouble()),
            duration: const Duration(milliseconds: 420),
            curve: kEase,
            builder: (c, v, _) => FractionallySizedBox(widthFactor: v, heightFactor: 1, child: ColoredBox(color: cs.secondary)),
          ),
        ]),
      ),
    );
  }
}

class NavItem {
  const NavItem(this.label, this.icon, this.activeIcon);
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// Bottom navigation: icon, label and a dot under the current tab.
/// The same on Android and iPhone, inside each device's safe area.
class MinimalNavBar extends StatelessWidget {
  const MinimalNavBar({super.key, required this.items, required this.index, required this.onTap});
  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(top: BorderSide(color: cs.outline.withValues(alpha: 0.35), width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(child: _NavButton(key: Key('tab-${items[i].label}'), item: items[i], on: i == index, onTap: () => onTap(i))),
          ]),
        ),
      ),
    );
  }
}

/// Side rail for tablets and wide windows.
class MinimalRail extends StatelessWidget {
  const MinimalRail({super.key, required this.items, required this.index, required this.onTap, this.leading});
  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onTap;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(right: BorderSide(color: cs.outline.withValues(alpha: 0.35), width: 0.5))),
      child: SizedBox(
        width: 88,
        child: Column(children: [
          if (leading != null) Padding(padding: const EdgeInsets.symmetric(vertical: 20), child: leading!),
          const Spacer(),
          for (var i = 0; i < items.length; i++)
            SizedBox(height: 76, child: _NavButton(key: Key('tab-${items[i].label}'), item: items[i], on: i == index, onTap: () => onTap(i))),
          const Spacer(),
        ]),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({super.key, required this.item, required this.on, required this.onTap});
  final NavItem item;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = on ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.75);
    return Pressable(
      label: item.label,
      selected: on,
      scale: 0.92,
      onTap: onTap,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        AnimatedSwitcher(
          duration: kQuick,
          child: Icon(on ? item.activeIcon : item.icon, key: ValueKey(on), size: 24, color: color),
        ),
        const SizedBox(height: 3),
        AnimatedDefaultTextStyle(
          duration: kCalm,
          curve: kEase,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
          child: Text(item.label, maxLines: 1),
        ),
        const SizedBox(height: 4),
        Dot(on: on, size: 4),
      ]),
    );
  }
}

/// An icon in a thin grey ring with a word beside it: no fill, no box.
/// The ring and icon turn white while pressed.
class QuietAction extends StatefulWidget {
  const QuietAction({super.key, required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  State<QuietAction> createState() => _QuietActionState();
}

class _QuietActionState extends State<QuietAction> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = _down ? cs.primary : cs.onSurfaceVariant;
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: Pressable(
        label: widget.label,
        scale: 0.94,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedContainer(
              duration: kQuick,
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink.withValues(alpha: _down ? 0.9 : 0.5), width: 1.2)),
              child: Icon(widget.icon, size: 19, color: ink),
            ),
            const SizedBox(width: 10),
            Text(widget.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: _down ? cs.primary : cs.onSurface)),
          ]),
        ),
      ),
    );
  }
}
