import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('finance/lock');

/// Copies private text without Android showing it in a preview.
Future<void> copyPrivately(String text) async {
  try {
    await _channel.invokeMethod<void>('copy', text);
  } on MissingPluginException {
    await Clipboard.setData(ClipboardData(text: text));
  }
}

/// Whether the phone has a screen lock, and whether the app lock is on.
Future<({bool secure, bool on})> lockState() async {
  try {
    final state = await _channel.invokeMapMethod<String, bool>('state');
    return (secure: state?['secure'] == true, on: state?['on'] == true);
  } on MissingPluginException {
    return (secure: false, on: false);
  }
}

Future<bool> askUnlock() async => await _channel.invokeMethod<bool>('unlock') == true;

/// Covers the app until the user proves it is them. The phone's own screen lock
/// does the checking, so there is no new password that could be forgotten.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child, this.onUnlocked, this.onLocked, this.clock = DateTime.now});

  final Widget child;
  final VoidCallback? onUnlocked;
  final Future<void> Function()? onLocked;
  final DateTime Function() clock;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  /// Null until the phone says whether to lock.
  bool? _locked;
  bool _asking = false;
  DateTime? _leftAt;
  bool _didNotifyUnlocked = false;
  bool _deviceSecure = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _start() async {
    final state = await lockState();
    if (!mounted) return;
    setState(() {
      _deviceSecure = state.secure;
      // SQLCipher key release requires a secure device credential even when
      // the optional app-resume lock has been disabled.
      _locked = state.on || !state.secure;
    });
    if (_locked == true) {
      await _unlock();
    } else {
      _notifyUnlocked();
    }
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    try {
      final ok = await askUnlock();
      if (ok && mounted) {
        setState(() => _locked = false);
        _notifyUnlocked();
      }
    } finally {
      _asking = false;
    }
  }

  void _notifyUnlocked() {
    if (_didNotifyUnlocked) return;
    _didNotifyUnlocked = true;
    widget.onUnlocked?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_asking) {
      _leftAt = widget.clock();
    } else if (state == AppLifecycleState.resumed) {
      _relockIfAway();
    }
  }

  /// A minute away locks the app. Choosing a file takes less.
  Future<void> _relockIfAway() async {
    final left = _leftAt;
    _leftAt = null;
    if (left == null || widget.clock().difference(left).inSeconds < 60) return;
    final lock = await lockState();
    if (mounted && (lock.on || !lock.secure)) {
      setState(() {
        _deviceSecure = lock.secure;
        _locked = true;
        _didNotifyUnlocked = false;
      });
      await widget.onLocked?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _locked == false;
    return Stack(
      children: [
        // Kept, so that nothing typed is lost, but not drawn or readable.
        Offstage(offstage: !open, child: widget.child),
        if (!open)
          Material(
            child: Center(
              child: _locked == null
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.lock_outline, size: 48),
                        const SizedBox(height: 12),
                        const Text('My Finance is locked'),
                        const SizedBox(height: 8),
                        if (!_deviceSecure)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              'App lock is enabled, but this phone has no secure screen lock. Set a PIN, pattern, or password in Android Settings. Your financial data will remain locked until then.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _unlock, child: const Text('Unlock')),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}

/// The switch in Settings. Changing it needs the phone's lock both ways.
class AppLockSwitch extends StatefulWidget {
  const AppLockSwitch({super.key});

  @override
  State<AppLockSwitch> createState() => _AppLockSwitchState();
}

class _AppLockSwitchState extends State<AppLockSwitch> {
  bool _on = false;
  bool _secure = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = await lockState();
    if (mounted) {
      setState(() {
        _on = state.on;
        _secure = state.secure;
      });
    }
  }

  Future<void> _change(bool on) async {
    if (!await askUnlock()) return;
    await _channel.invokeMethod<void>('set', on);
    HapticFeedback.selectionClick();
    await _load();
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        title: const Text('App lock'),
        subtitle: Text(_secure
            ? 'Ask for your phone PIN or fingerprint to open the app.'
            : 'Set a screen lock on your phone first.'),
        value: _on && _secure,
        onChanged: _secure ? _change : null,
      );
}
