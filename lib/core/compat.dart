import 'package:flutter/widgets.dart';


// ignore: deprecated_member_use
bool tickersOn(BuildContext context) => TickerMode.of(context);

ReorderCallback reorderTo(void Function(int from, int to) move) => (from, to) {
  if (to > from) to -= 1;
  if (from != to) move(from, to);
};
