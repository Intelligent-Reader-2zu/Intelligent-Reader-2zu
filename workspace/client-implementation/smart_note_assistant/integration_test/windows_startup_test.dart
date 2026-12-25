import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smart_note_assistant/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows app reaches a sign-in or signed-in page', (
    tester,
  ) async {
    await app.main();

    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      if (_hasReachedAnEntryPage(tester)) {
        return;
      }
    }

    expect(_hasReachedAnEntryPage(tester), isTrue);
  });
}

bool _hasReachedAnEntryPage(WidgetTester tester) {
  return find.text('欢迎回来').evaluate().isNotEmpty ||
      find.text('我的账号').evaluate().isNotEmpty;
}
