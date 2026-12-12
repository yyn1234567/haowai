import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/default_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('默认行为默认每次询问，改完能存下来', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = DefaultActionController();
    await controller.load();
    expect(controller.deleteAction, EditTarget.ask);
    expect(controller.overwriteAction, EditTarget.ask);
    expect(controller.deleteLabel, '每次询问');

    await controller.setDelete(EditTarget.cloud);
    await controller.setOverwrite(EditTarget.local);

    final again = DefaultActionController();
    await again.load();
    expect(again.deleteAction, EditTarget.cloud);
    expect(again.overwriteAction, EditTarget.local);
    expect(again.deleteLabel, '仅删除云端');
    expect(again.overwriteLabel, '仅修改本地');
  });
}
