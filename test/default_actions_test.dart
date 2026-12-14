import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/default_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('覆盖默认每次询问，改完能存下来', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = DefaultActionController();
    await controller.load();
    expect(controller.overwriteAction, EditTarget.ask);
    expect(controller.overwriteLabel, '每次询问');

    await controller.setOverwrite(EditTarget.local);

    final again = DefaultActionController();
    await again.load();
    expect(again.overwriteAction, EditTarget.local);
    expect(again.overwriteLabel, '仅修改本地');
  });
}
