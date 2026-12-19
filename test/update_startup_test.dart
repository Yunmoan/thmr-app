import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thmr_app/main.dart' show finishAppStartup;

void main() {
  testWidgets('update confirmation waits for the window and grace period',
      (tester) async {
    final ready = Completer<void>();
    var acknowledgements = 0;
    final startup = finishAppStartup(
      showWindow: () => ready.future,
      acknowledge: () async => acknowledgements++,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    expect(acknowledgements, 0);
    ready.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(acknowledgements, 0);
    await tester.pump(const Duration(seconds: 1));
    await startup;
    expect(acknowledgements, 1);
  });

  testWidgets('a window startup failure never confirms the update',
      (tester) async {
    var acknowledged = false;
    final startup = finishAppStartup(
      showWindow: () async => throw StateError('window failed'),
      acknowledge: () async => acknowledged = true,
    );
    await expectLater(startup, throwsStateError);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(acknowledged, isFalse);
  });

  testWidgets('other platforms observe the first frame before confirming',
      (tester) async {
    var acknowledged = false;
    final startup = finishAppStartup(
      acknowledge: () async => acknowledged = true,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(acknowledged, isFalse);
    await tester.pump(const Duration(seconds: 1));
    await startup;
    expect(acknowledged, isTrue);
  });
}
