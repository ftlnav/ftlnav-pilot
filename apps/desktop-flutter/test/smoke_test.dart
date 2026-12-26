import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftlnav_pilot_flutter/main.dart';

void main() {
  testWidgets('PilotFlutterApp builds first frame without throwing', (tester) async {
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const PilotFlutterApp());
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('FTL Nav Pilot'), findsOneWidget);
  });
}
