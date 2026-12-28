import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zakar_windows/auth.dart';
import 'package:zakar_windows/keep_awake.dart';

/// 실제 Windows에서만 확인할 수 있는 것: 로그인 정보 암호화 저장, 잠자기 방지
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('로그인 정보를 저장하고 읽고 지운다', (tester) async {
    final store = SecureSessionStore();
    final value = '{"name":"홍길동","refreshToken":"${'x' * 3000}"}';
    await store.write(value);
    expect(await store.read(), value);
    await store.delete();
    expect(await store.read(), null);
  });

  testWidgets('잠자기 방지를 켜고 끈다', (tester) async {
    keepAwake(true);
    keepAwake(false);
  });
}
