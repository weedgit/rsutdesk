// flutter/lib/desktop/pages/desktop_keyboard_shortcuts_page.dart
//
// Desktop shell for the Keyboard Shortcuts configuration page. Users land
// here from the General settings tab. The page exposes:
//   * A top-level enable/disable toggle (mirrors the General-tab toggle —
//     same JSON key, same semantics).
//   * A grouped, scrollable list of actions, each with a current binding and
//     edit / clear icons.
//   * An AppBar "Reset to defaults" action with a confirmation dialog.
//
// All edits write back to LocalConfig under [kShortcutLocalConfigKey] in the
// canonical {enabled, bindings:[{action,mods,key}]} shape that the Rust and
// Web matchers consume.
//
// The body — group definitions, JSON I/O, conflict-replace flow,
// recording-dialog round-trip — lives in
// `common/widgets/keyboard_shortcuts/page_body.dart` and is shared with the
// mobile shell at `mobile/pages/mobile_keyboard_shortcuts_page.dart`.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../common/widgets/keyboard_shortcuts/page_body.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';

class DesktopKeyboardShortcutsPage extends StatefulWidget {
  const DesktopKeyboardShortcutsPage({Key? key}) : super(key: key);

  @override
  State<DesktopKeyboardShortcutsPage> createState() =>
      _DesktopKeyboardShortcutsPageState();
}

class _DesktopKeyboardShortcutsPageState
    extends State<DesktopKeyboardShortcutsPage> {
  final GlobalKey<KeyboardShortcutsPageBodyState> _bodyKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final foregroundColor =
        AppBarTheme.of(context).titleTextStyle?.color ?? Colors.white;
    return Scaffold(
      appBar: AppBar(
        title: Text(translate('Keyboard shortcuts')),
        actions: [
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: foregroundColor),
            onPressed: () =>
                _bodyKey.currentState?.resetToDefaultsWithConfirm(),
            icon: const Icon(Icons.restore),
            label: Text(translate('Reset to defaults')),
          ).marginOnly(right: 12),
        ],
      ),
      body: Column(
        children: [
          if (isWindows && kTeamLanOnly) const _TeamGlobalShortcuts(),
          Expanded(
            child: KeyboardShortcutsPageBody(
              key: _bodyKey,
              compact: true,
              showMasterToggles: false,
            ),
          ),
        ],
      ),
    );
  }
}

class _TeamGlobalShortcuts extends StatefulWidget {
  const _TeamGlobalShortcuts();

  @override
  State<_TeamGlobalShortcuts> createState() => _TeamGlobalShortcutsState();
}

class _TeamGlobalShortcutsState extends State<_TeamGlobalShortcuts> {
  static const _actions = <(String, String, String)>[
    ('team-hotkey-close', 'Close all windows', 'shift:pause'),
    ('team-hotkey-minimize', 'Minimize / restore all windows', 'shift:scroll'),
    ('team-hotkey-opacity-down', 'Decrease opacity', 'shift:home'),
    ('team-hotkey-opacity-up', 'Increase opacity', 'shift:end'),
    (
      'team-hotkey-remote-front',
      'Bring remote windows forward',
      'ctrl+alt:home'
    ),
    ('team-hotkey-main-front', 'Bring main window forward', 'ctrl+shift:home'),
  ];
  static const _modifiers = [
    'shift',
    'ctrl',
    'alt',
    'ctrl+shift',
    'ctrl+alt',
    'alt+shift',
    'ctrl+alt+shift',
  ];
  static const _keys = ['pause', 'scroll', 'home', 'end'];

  String _value((String, String, String) action) {
    final stored = bind.mainGetLocalOption(key: action.$1);
    return stored.isEmpty ? action.$3 : stored;
  }

  String _label(String value) => value
      .replaceAll('ctrl', 'Ctrl')
      .replaceAll('alt', 'Alt')
      .replaceAll('shift', 'Shift')
      .replaceAll('pause', 'Pause/Break')
      .replaceAll('scroll', 'Scroll Lock')
      .replaceAll('home', 'Home')
      .replaceAll('end', 'End')
      .replaceAll(':', '+');

  Future<void> _change((String, String, String) action, String value) async {
    if (_actions
        .any((other) => other.$1 != action.$1 && _value(other) == value)) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Shortcut already in use'),
          content: const Text('Choose a different shortcut for this action.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    await bind.mainSetLocalOption(key: action.$1, value: value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final choices = [
      for (final modifier in _modifiers)
        for (final key in _keys) '$modifier:$key',
    ];
    return ExpansionTile(
      title: const Text('Team global shortcuts'),
      subtitle:
          const Text('Available even when another application is focused'),
      children: [
        for (final action in _actions)
          ListTile(
            title: Text(action.$2),
            trailing: DropdownButton<String>(
              value:
                  choices.contains(_value(action)) ? _value(action) : action.$3,
              items: [
                for (final choice in choices)
                  DropdownMenuItem(value: choice, child: Text(_label(choice))),
              ],
              onChanged: (value) {
                if (value != null) _change(action, value);
              },
            ),
          ),
      ],
    );
  }
}
