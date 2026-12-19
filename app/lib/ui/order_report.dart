/// Words for a command's result: what an order actually filled, not just
/// that the engine accepted it.
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';

/// The snack-bar text for [label]'s result [r].
String reportResult(String label, CommandResult r) => switch (r) {
  CommandErr(:final error) => '$label failed: $error',
  CommandOk(:final value) when value is OrderResult => _order(label, value),
  CommandOk() => '$label: done',
};

String _order(String label, OrderResult o) {
  if (o.status == 'REJECTED') return '$label rejected: ${o.reason}';
  if (o.status == 'STOP_PENDING') return '$label: stop armed';
  final filled = o.filledQty > 1e-9
      ? 'filled ${qty(o.filledQty)} @ ${px(o.avgPrice ?? 0)}'
      : 'nothing filled';
  final resting = o.status == 'RESTING'
      ? ', ${qty(o.remainingQty)} resting in the book'
      : '';
  final why = o.reason == null ? '' : ' (${o.reason})';
  return '$label: $filled$resting$why';
}

/// Most units the player can buy (positive) or sell (positive) now at the
/// book's sweep price, under the same risk check the exchange runs.
double maxOrderQty(WorldState w, Account acct, String instId, String side) {
  final inst = w.instruments[instId];
  final book = w.books[instId];
  if (inst == null || book == null) return 0;
  // Ask the risk check for a huge size: it returns the cap.
  const huge = 1e15;
  final est =
      (side == 'BUY' ? bestAsk(book) : bestBid(book)) ?? markPrice(w, instId);
  final cap = maxAllowedQty(w, acct, inst, side, huge, est, 'PLAYER');
  return cap.floorToDouble();
}
