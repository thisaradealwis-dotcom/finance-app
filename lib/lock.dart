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
  const LockGate({
    super.key,
    required this.child,
    this.onUnlocked,
    this.onLocked,
  });

  final Widget child;
  final Future<void> Function()? onUnlocked;
  final Future<void> Function()? onLocked;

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
  bool _closingStore = false;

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
      _locked = state.on || !state.secure;
    });
    if (_locked == true) {
      await _unlock();
    } else {
      await _notifyUnlocked();
    }
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    try {
      final ok = await askUnlock();
      if (ok && mounted) {
        setState(() => _locked = false);
        await _notifyUnlocked();
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _notifyUnlocked() async {
    if (_didNotifyUnlocked) return;
    _didNotifyUnlocked = true;
    await widget.onUnlocked?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_asking) {
      _leftAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      _relockIfAway();
    }
  }

  /// A minute away locks the app. Choosing a file takes less.
  Future<void> _relockIfAway() async {
    final left = _leftAt;
    _leftAt = null;
    if (left == null) return;
    final awaySeconds = DateTime.now().difference(left).inSeconds;
    final lock = await lockState();
    if (!mounted) return;
    final mustLock = !lock.secure || (lock.on && awaySeconds >= 60);
    if (!mustLock) {
      setState(() => _deviceSecure = lock.secure);
      return;
    }
    final wasOpen = _locked == false;
    setState(() {
      _deviceSecure = lock.secure;
      _locked = true;
      _didNotifyUnlocked = false;
    });
    if (wasOpen) {
      setState(() => _closingStore = true);
      try {
        await widget.onLocked?.call();
      } catch (_) {
        // Keep the gate closed if the database could not be closed safely.
        return;
      }
      if (mounted) setState(() => _closingStore = false);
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
                              'A secure screen lock is required to protect financial records. Set a PIN, pattern, or password in Android Settings. Your financial data will remain locked until then.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _closingStore || _asking ? null : _unlock,
                          child: const Text('Unlock'),
                        ),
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
    await _load();
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        title: const Text('App lock'),
        subtitle: Text(_secure
            ? 'Ask for your phone PIN, pattern, or password to open the app.'
            : 'Set a screen lock on your phone first.'),
        value: _on && _secure,
        onChanged: _secure ? _change : null,
      );
}
