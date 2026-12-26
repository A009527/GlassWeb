import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// Frosted text input used across dialogs and forms.
class GlassTextField extends StatelessWidget {
  const GlassTextField({
    super.key,
    required this.controller,
    this.hintText,
    this.labelText,
    this.prefixIcon,
    this.suffix,
    this.keyboardType,
    this.onSubmitted,
    this.onChanged,
    this.maxLines = 1,
    this.minLines,
    this.autofocus = false,
    this.readOnly = false,
    this.obscureText = false,
    this.monospace = false,
    this.textStyle,
    this.textInputAction,
  });

  final TextEditingController controller;
  final String? hintText;
  final String? labelText;
  final IconData? prefixIcon;
  final Widget? suffix;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final int maxLines;
  final int? minLines;
  final bool autofocus;
  final bool readOnly;
  final bool obscureText;
  final bool monospace;
  final TextStyle? textStyle;
  final TextInputAction? textInputAction;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textColor = Theme.of(context).colorScheme.onSurface;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: Colors.white.withValues(alpha: dark ? 0.07 : 0.45),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.16 : 0.85),
        ),
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        onSubmitted: onSubmitted,
        onChanged: onChanged,
        maxLines: obscureText ? 1 : maxLines,
        minLines: minLines,
        autofocus: autofocus,
        readOnly: readOnly,
        obscureText: obscureText,
        textInputAction: textInputAction,
        style:
            textStyle ??
            TextStyle(
              color: textColor,
              fontSize: 15,
              fontFamily: monospace ? 'monospace' : null,
            ),
        cursorColor: GlassColors.cyan,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          hintText: hintText,
          labelText: labelText,
          labelStyle: TextStyle(color: textColor.withValues(alpha: 0.6)),
          floatingLabelBehavior: FloatingLabelBehavior.auto,
          hintStyle: TextStyle(color: textColor.withValues(alpha: 0.38)),
          prefixIcon: prefixIcon == null
              ? null
              : Icon(
                  prefixIcon,
                  size: 20,
                  color: textColor.withValues(alpha: 0.6),
                ),
          suffixIcon: suffix,
        ),
      ),
    );
  }
}
