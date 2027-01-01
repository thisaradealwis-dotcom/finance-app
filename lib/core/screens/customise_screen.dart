import 'package:flutter/material.dart';

import '../design.dart';
import '../../advisor/home_cards/home_cards.dart';

/// Tick what Home shows and drag the cards into order.
class CustomiseScreen extends StatefulWidget {
  const CustomiseScreen({super.key, required this.layout});
  final HomeLayout layout;

  @override
  State<CustomiseScreen> createState() => _CustomiseScreenState();
}

class _CustomiseScreenState extends State<CustomiseScreen> {
  HomeLayout get _layout => widget.layout;

  void _change(VoidCallback change) {
    setState(change);
    _layout.save();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Customise Home'),
          actions: [
            TextButton(
              onPressed: () => _change(() {
                final standard = HomeLayout.standard();
                _layout.order.setAll(0, standard.order);
                _layout.shown
                  ..clear()
                  ..addAll(standard.shown);
              }),
              child: const Text('Reset'),
            ),
          ],
        ),
        body: ReorderableListView(
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.all(16),
          header: const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('Tick a card to show it on Home. Hold the handle and drag to move it.',
                style: TextStyle(color: mutedTone)),
          ),
          // onReorderItem is not in every Flutter version the build may use.
          // ignore: deprecated_member_use
          onReorder: (from, to) => _change(() {
            final card = _layout.order.removeAt(from);
            _layout.order.insert(to > from ? to - 1 : to, card);
          }),
          children: [
            for (var i = 0; i < _layout.order.length; i++)
              Padding(
                key: ValueKey(_layout.order[i]),
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _layout.shown.contains(_layout.order[i]),
                    title: Text(_layout.order[i].title,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(_layout.order[i].detail),
                    secondary: ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Icon(Icons.drag_handle_rounded),
                      ),
                    ),
                    onChanged: (on) => _change(() {
                      if (on == true) {
                        _layout.shown.add(_layout.order[i]);
                      } else {
                        _layout.shown.remove(_layout.order[i]);
                      }
                    }),
                  ),
                ),
              ),
          ],
        ),
      );
}
