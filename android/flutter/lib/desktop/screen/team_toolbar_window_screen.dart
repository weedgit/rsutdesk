import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Team edition: a separate always-opaque top-level window that hosts controls
/// for a session.
///
/// The session window uses a uniform native alpha (LWA_ALPHA) that fades the
/// whole window - including any in-window toolbar. This satellite window is
/// never faded, so its controls stay fully opaque (100%) while the session
/// image fades.
///
/// M2: a working opacity control. The slider does NOT fade this window; it
/// sends the value to the *session* window over the existing `team_opacity`
/// method channel, which applies the LWA_ALPHA fade there. No session FFI is
/// needed for this. (Full toolbar menus, which need a live second FFI, are a
/// later milestone.)
class TeamToolbarWindowScreen extends StatelessWidget {
  final Map<String, dynamic> params;

  const TeamToolbarWindowScreen({Key? key, required this.params})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final String peerId = (params['id'] ?? '').toString();
    final int? sessionWindowId =
        (params['session_window_id'] as num?)?.toInt();
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        backgroundColor: const Color(0xFF202124),
        body: _TeamToolbarBar(
          peerId: peerId,
          sessionWindowId: sessionWindowId,
        ),
      ),
    );
  }
}

class _TeamToolbarBar extends StatefulWidget {
  final String peerId;
  final int? sessionWindowId;

  const _TeamToolbarBar({
    Key? key,
    required this.peerId,
    required this.sessionWindowId,
  }) : super(key: key);

  @override
  State<_TeamToolbarBar> createState() => _TeamToolbarBarState();
}

class _TeamToolbarBarState extends State<_TeamToolbarBar> {
  late double _value;

  @override
  void initState() {
    super.initState();
    _value = getTeamRemoteWindowOpacity().toDouble();
  }

  // Apply [v]% opacity to the SESSION window (not this one), and persist it.
  void _apply(double v, {bool save = false}) {
    setState(() => _value = v);
    final percent = v.round();
    final sid = widget.sessionWindowId;
    if (sid != null) {
      DesktopMultiWindow.invokeMethod(sid, kWindowEventTeamOpacity, percent)
          .catchError((e) {
        debugPrint('team toolbar -> session setOpacity: $e');
        return null;
      });
    }
    if (save) {
      bind.mainSetLocalOption(
          key: kOptionTeamRemoteWindowOpacity, value: percent.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.opacity, size: 18, color: Colors.white70),
          const SizedBox(width: 8),
          const Text('Opacity', style: TextStyle(color: Colors.white)),
          Expanded(
            child: Slider(
              value: _value.clamp(kTeamRemoteWindowOpacityMin.toDouble(),
                  kTeamRemoteWindowOpacityMax.toDouble()),
              min: kTeamRemoteWindowOpacityMin.toDouble(),
              max: kTeamRemoteWindowOpacityMax.toDouble(),
              divisions:
                  (kTeamRemoteWindowOpacityMax - kTeamRemoteWindowOpacityMin),
              activeColor: cs.primary,
              label: '${_value.round()}%',
              onChanged: (v) => _apply(v),
              onChangeEnd: (v) => _apply(v, save: true),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text('${_value.round()}%',
                textAlign: TextAlign.right,
                style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}
