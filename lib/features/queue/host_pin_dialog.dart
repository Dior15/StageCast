import 'package:flutter/material.dart';

import '../../core/stage_theme.dart';
import '../../core/tv_focus_button.dart';

/// Mode for [HostPinDialog].
enum HostPinEntryMode { setAndLock, unlock }

/// Shared 3x4 D-pad navigable 4-digit Host PIN dialog used by both
/// [StageDrawer] and `SettingsModal > Phone Remote`.
class HostPinDialog extends StatefulWidget {
  const HostPinDialog({
    super.key,
    required this.mode,
    required this.onSubmit,
  });

  final HostPinEntryMode mode;
  final String? Function(String pin) onSubmit;

  @override
  State<HostPinDialog> createState() => _HostPinDialogState();
}

class _HostPinDialogState extends State<HostPinDialog> {
  String _pinBuffer = '';
  String? _pinError;

  void _append(String digit) {
    if (_pinBuffer.length >= 4) return;
    setState(() {
      _pinBuffer += digit;
      _pinError = null;
    });
  }

  void _backspace() {
    if (_pinBuffer.isEmpty) return;
    setState(() {
      _pinBuffer = _pinBuffer.substring(0, _pinBuffer.length - 1);
      _pinError = null;
    });
  }

  void _submit() {
    if (_pinBuffer.length != 4) return;
    final String? error = widget.onSubmit(_pinBuffer);
    if (error != null && mounted) {
      setState(() {
        _pinBuffer = '';
        _pinError = error;
      });
    }
  }

  Widget _digitButton(String digit, {bool autofocus = false}) {
    return Expanded(
      child: TvFocusButton(
        label: digit,
        autofocus: autofocus,
        expand: true,
        padding: const EdgeInsets.symmetric(vertical: 11),
        onPressed: () => _append(digit),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool isSet = widget.mode == HostPinEntryMode.setAndLock;
    final bool compactViewport = MediaQuery.sizeOf(context).height < 460;
    return Dialog(
      backgroundColor: theme.hudSurfaceElevated,
      insetPadding: compactViewport
          ? const EdgeInsets.symmetric(horizontal: 32, vertical: 10)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.hudBorderStrong, width: 1.5),
      ),
      child: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(compactViewport ? 14 : 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  isSet ? 'Set 4-Digit Host PIN' : 'Enter Host PIN',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List<Widget>.generate(4, (int i) {
                    final bool filled = i < _pinBuffer.length;
                    return Container(
                      width: 44,
                      height: 44,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: theme.stageBackground,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: filled
                              ? theme.focusAccent
                              : theme.hudBorderStrong,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        filled ? '●' : '',
                        style: TextStyle(
                          color: theme.focusAccent,
                          fontSize: 18,
                        ),
                      ),
                    );
                  }),
                ),
                if (_pinError != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    _pinError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: theme.statusRed,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    _digitButton('1', autofocus: true),
                    const SizedBox(width: 8),
                    _digitButton('2'),
                    const SizedBox(width: 8),
                    _digitButton('3'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    _digitButton('4'),
                    const SizedBox(width: 8),
                    _digitButton('5'),
                    const SizedBox(width: 8),
                    _digitButton('6'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    _digitButton('7'),
                    const SizedBox(width: 8),
                    _digitButton('8'),
                    const SizedBox(width: 8),
                    _digitButton('9'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TvFocusButton(
                        label: 'Del',
                        variant: TvButtonVariant.subtle,
                        expand: true,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        onPressed: _pinBuffer.isNotEmpty ? _backspace : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _digitButton('0'),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TvFocusButton(
                        label: isSet ? 'Lock' : 'Unlock',
                        variant: TvButtonVariant.primary,
                        selected: _pinBuffer.length == 4,
                        expand: true,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        onPressed: _pinBuffer.length == 4 ? _submit : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TvFocusButton(
                  label: 'Cancel',
                  variant: TvButtonVariant.subtle,
                  compact: true,
                  expand: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
