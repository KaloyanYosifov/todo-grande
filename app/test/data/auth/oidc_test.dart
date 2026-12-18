import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/auth/oidc.dart';

void main() {
  test('returnPath keeps an app page of the same origin', () {
    expect(
      returnPath('/#/settings?google=connected'),
      '/#/settings?google=connected',
    );
    expect(returnPath('/#/notes/n1'), '/#/notes/n1');
  });

  test('returnPath gives / for no page, another origin or the callback', () {
    expect(returnPath(null), '/');
    expect(returnPath(''), '/');
    expect(returnPath('//evil.test/x'), '/');
    expect(returnPath('https://evil.test/'), '/');
    expect(returnPath('/auth/callback?code=x'), '/');
  });
}
