import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/main.dart';

void main() {
  testWidgets('shows the Jidar lock placeholder', (WidgetTester tester) async {
    await tester.pumpWidget(const JidarApp());

    expect(find.text('Jidar'), findsOneWidget);
    expect(find.text('Your personal digital safe.'), findsOneWidget);
  });
}
