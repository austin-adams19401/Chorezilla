import 'package:chorezilla/logic/kiosk_idle.dart';
import 'package:chorezilla/themes/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Parent control for how long a shared device waits before leaving a kid's
/// screen. Stored only in shared preferences on this device.
class KioskIdleSettingCard extends StatefulWidget {
  const KioskIdleSettingCard({super.key});

  @override
  State<KioskIdleSettingCard> createState() => _KioskIdleSettingCardState();
}

class _KioskIdleSettingCardState extends State<KioskIdleSettingCard> {
  int _seconds = KioskIdleTimeouts.defaultSeconds;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final stored = prefs.containsKey(KioskIdleTimeouts.storageKey)
        ? prefs.getInt(KioskIdleTimeouts.storageKey)
        : null;
    setState(() {
      _seconds = KioskIdleTimeouts.fromStored(stored).inSeconds;
      _ready = true;
    });
  }

  Future<void> _select(int seconds) async {
    setState(() => _seconds = seconds);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(KioskIdleTimeouts.storageKey, seconds);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ts = Theme.of(context).textTheme;
    final custom = !KioskIdleTimeouts.options.any((o) => o.seconds == _seconds);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.timer_outlined, color: AppTheme.zillaGreen),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Shared screen timeout',
                  style: ts.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'In kid view, return to the profile grid after the screen sits idle, so the next kid does not land in the previous kid\'s chores. Saved on this device only.',
            style: ts.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          if (!_ready)
            const SizedBox(
              height: 32,
              width: 32,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in KioskIdleTimeouts.options)
                  ChoiceChip(
                    label: Text(option.label),
                    selected: _seconds == option.seconds,
                    onSelected: (_) => _select(option.seconds),
                  ),
              ],
            ),
          if (_ready && custom) ...[
            const SizedBox(height: 8),
            Text(
              'Custom: $_seconds seconds',
              style: ts.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}
