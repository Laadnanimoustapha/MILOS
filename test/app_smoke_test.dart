import 'package:flutter_test/flutter_test.dart';

import 'package:milos/app_shell.dart';

void main() {
  testWidgets('app boots to the bold-editorial preview', (tester) async {
    await tester.pumpWidget(const MilosApp());
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Your Tasks'), findsOneWidget);
  });
}
