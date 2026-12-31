import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:tabame/models/classes/subscription_models.dart';
import 'package:tabame/widgets/interface/trktivity/trktivity_heat_map.dart';

/// A step of 24 hours is not always a day in local time, so these tests can only
/// fail on a system whose time zone changes the clocks (Europe, North America).
void main() {
  Subscription weekly(DateTime start) => Subscription(
        id: 'weekly',
        name: 'Weekly',
        logoUrl: '',
        amount: 1,
        currency: 'USD',
        billingCycle: BillingCycle.weekly,
        startDate: start,
        categoryId: '',
        color: Colors.blue,
        isActive: true,
      );

  // One start before the clocks go forward and one before they go back.
  for (final DateTime start in <DateTime>[DateTime(2026, 1, 5), DateTime(2026, 7, 6)]) {
    final String from = DateFormat('yyyy-MM-dd').format(start);

    test('a weekly subscription from $from is billed every seventh day', () {
      final Subscription subscription = weekly(start);
      for (int i = 0; i < 400; i++) {
        final DateTime day = DateTime(start.year, start.month, start.day + i);
        expect(subscription.isBillingOnDate(day), i % 7 == 0, reason: '$day');
      }
    });

    test('the next bill of a weekly subscription from $from keeps its weekday', () {
      final DateTime next = weekly(start).nextBillingDate;
      expect(next.weekday, start.weekday);
      expect(next.hour, start.hour);
    });

    testWidgets('the heat map from $from has every day once, up to today', (WidgetTester tester) async {
      final Directory folder = Directory.systemTemp.createTempSync('trktivity');
      addTearDown(() => folder.deleteSync(recursive: true));
      File('${folder.path}/cumulative.json').writeAsStringSync(jsonEncode(<String, int>{from: 10}));

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TrktivityHeatMap(allDates: <String>[from], folder: folder.path)),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Last Year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All Time').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();

      final DateFormat format = DateFormat('yyyy-MM-dd');
      final DateTime now = DateTime.now();
      final List<String> expected = <String>[
        for (DateTime day = start; !day.isAfter(now); day = DateTime(day.year, day.month, day.day + 1))
          format.format(day),
      ];
      final TrktivityHeatMapState state = tester.state(find.byType(TrktivityHeatMap));
      expect(state.displayDays.map(format.format).toList(), expected);
    });
  }
}
