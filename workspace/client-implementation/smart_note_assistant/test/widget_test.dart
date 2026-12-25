import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_note_assistant/auth_api.dart';
import 'package:smart_note_assistant/main.dart';

void main() {
  testWidgets('shows login and registration options', (tester) async {
    await tester.pumpWidget(
      MyApp(authApi: AuthApi(tokenStore: MemoryAuthTokenStore())),
    );
    await tester.pumpAndSettle();

    expect(find.text('智能笔记助手'), findsOneWidget);
    expect(find.text('欢迎回来'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('还没有账号？立即注册'), findsOneWidget);
    if (Platform.isLinux) {
      expect(find.text('记住登录状态'), findsNothing);
      expect(find.text('Linux 使用临时登录状态，关闭客户端后需要重新登录。'), findsOneWidget);
    } else {
      expect(find.text('记住登录状态'), findsOneWidget);
    }
  });

  testWidgets('registration form asks for email and password confirmation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MyApp(authApi: AuthApi(tokenStore: MemoryAuthTokenStore())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('还没有账号？立即注册'));
    await tester.pumpAndSettle();

    expect(find.text('创建账号'), findsOneWidget);
    expect(find.text('邮箱'), findsOneWidget);
    expect(find.text('确认密码'), findsOneWidget);
    expect(find.text('至少10个字符，且不能全部由数字组成'), findsOneWidget);
    expect(find.text('注册并登录'), findsOneWidget);
  });
}
