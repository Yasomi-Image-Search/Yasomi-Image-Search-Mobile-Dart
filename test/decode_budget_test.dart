import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/decode_budget.dart';

void main() {
  test(
    'decode admission is bounded and disposed queued work never executes',
    () async {
      final budget = DecodeBudget();
      final release = Completer<void>();
      final running = [
        budget.run(() => release.future),
        budget.run(() => release.future),
      ];
      final requests = List.generate(8, (_) => DecodeRequest());
      var executed = 0;
      final waiting = [
        for (final request in requests)
          budget.run(() async {
            executed++;
          }, request: request),
      ];
      expect(budget.active, 2);
      expect(budget.waiting, 8);
      await expectLater(budget.run(() async {}), throwsA(isA<DecodeBusy>()));
      final cancelled = [
        for (final job in waiting)
          expectLater(job, throwsA(isA<DecodeCancelled>())),
      ];
      for (final request in requests) {
        request.cancel();
      }
      expect(budget.waiting, 0);
      release.complete();
      await Future.wait([...running, ...cancelled]);
      expect(executed, 0);
      expect(budget.active, 0);
    },
  );
  test(
    'cancellation after handoff releases its lease and admits the next preview',
    () async {
      final budget = DecodeBudget();
      final a = Completer<void>();
      final b = Completer<void>();
      final runningA = budget.run(() => a.future);
      final runningB = budget.run(() => b.future);
      final request = DecodeRequest();
      var staleExecuted = false;
      final cancelled = expectLater(
        budget.run(() async {
          staleExecuted = true;
        }, request: request),
        throwsA(isA<DecodeCancelled>()),
      );
      var nextExecuted = false;
      final next = budget.run(() async {
        nextExecuted = true;
      });
      final handoffCancellation = a.future.then((_) {
        expect(budget.waiting, 1);
        request.cancel();
      });
      a.complete();
      await handoffCancellation;
      b.complete();
      await Future.wait([runningA, runningB, cancelled, next]);
      expect(staleExecuted, false);
      expect(nextExecuted, true);
      expect(budget.active, 0);
      expect(budget.waiting, 0);
    },
  );
}
