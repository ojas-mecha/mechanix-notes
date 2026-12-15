import 'package:flutter/material.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_bottom_bar.dart';
import 'package:widgets/widgets.dart';

class EditorFormattingToolbar extends StatefulWidget {
  const EditorFormattingToolbar({super.key});

  static const openButtonKey = Key('editor_toolbar_open_button');

  @override
  State<EditorFormattingToolbar> createState() =>
      _EditorFormattingToolbarState();
}

class _EditorFormattingToolbarState extends State<EditorFormattingToolbar> {
  static final _slideTween = Tween<Offset>(
    begin: const Offset(0, 0.25),
    end: Offset.zero,
  );

  bool _open = false;

  void _openBar() {
    if (!_open) setState(() => _open = true);
  }

  void _closeBar() {
    if (_open) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: _slideTween.animate(animation),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.bottomCenter,
        children: [...previous, ?current],
      ),
      child: _open
          ? Align(
              key: const ValueKey('toolbar'),
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(26, 0, 26, 20),
                child: EditorBottomBar(onClose: _closeBar),
              ),
            )
          : Align(
              key: const ValueKey('fab'),
              alignment: Alignment.bottomRight,
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.only(right: 24, bottom: 44),
                child: MechanixFloatingActionButton(
                  key: EditorFormattingToolbar.openButtonKey,
                  icon: const Icon(Icons.text_format),
                  onPressed: _openBar,
                ),
              ),
            ),
    );
  }
}
