import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mailflow/main.dart';
import 'package:mailflow/screens/dashboard_screen.dart';
import 'package:mailflow/screens/splash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SplashScreen renders MailFlow branding and transitions to Dashboard',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MailFlowApp(
        homeOverride: SplashScreen(splashDuration: Duration(milliseconds: 100)),
      ),
    );

    expect(find.text('MailFlow'), findsOneWidget);
    expect(find.text('Email Automation, Simplified'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(DashboardScreen), findsOneWidget);
  });

  testWidgets('DashboardScreen renders empty state and action buttons',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MailFlowApp(homeOverride: DashboardScreen()),
    );

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Schedule New Email'), findsOneWidget);
    expect(find.text('No emails scheduled yet'), findsOneWidget);
    expect(find.byIcon(Icons.contacts_outlined), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
  });

  testWidgets('DashboardScreen displays simulation banner when enabled',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'simulation_mode_enabled': true});

    await tester.pumpWidget(
      const MailFlowApp(homeOverride: DashboardScreen()),
    );

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 600));

    expect(
      find.textContaining('Simulation Mode is active'),
      findsOneWidget,
    );
  });
}
