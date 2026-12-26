import 'package:flutter/services.dart';

class NativeException implements Exception {
  NativeException(this.message);
  final String message;

  @override
  String toString() => message;
}

class Native {
  static const _ch = MethodChannel('haowai/native');

  static Future<bool> closeToTray() async =>
      await _ch.invokeMethod<bool>('closeToTray') ?? false;

  static Future<void> setCloseToTray(bool value) =>
      _ch.invokeMethod<void>('setCloseToTray', {'value': value});

  static Future<void> notify(String title, String body) async {
    try {
      await _ch.invokeMethod<void>('notify', {'title': title, 'body': body});
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  // 返回 ok / ok_miui / need_permission / no_handler / missing / error:xxx
  static Future<String> installApk(String path) async {
    try {
      final r = await _ch.invokeMethod<String>('installApk', {'path': path});
      return r ?? 'unknown';
    } on PlatformException catch (e) {
      return 'error:${e.message ?? e.code}';
    } on MissingPluginException {
      return 'error:插件未注册';
    }
  }

  static Future<void> openInstallSettings() async {
    try {
      await _ch.invokeMethod<void>('openInstallSettings');
    } catch (_) {}
  }

  static Future<bool> openUrl(String url, {String? androidPackage}) async {
    try {
      final r = await _ch.invokeMethod<bool>('openUrl', {
        'url': url,
        if (androidPackage != null) 'package': androidPackage,
      });
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List?> pickImage() async {
    try {
      final r = await _ch.invokeMethod<Uint8List>('pickImage');
      return r;
    } on PlatformException catch (e) {
      throw NativeException(e.message ?? '选择图片失败');
    } on MissingPluginException {
      throw NativeException('插件未注册');
    }
  }

  // 返回 ok / cancelled / error:xxx
  static Future<String> exportText(String filename, String content) async {
    try {
      final r = await _ch.invokeMethod<String>('exportText', {
        'filename': filename,
        'content': content,
      });
      return r ?? 'unknown';
    } on PlatformException catch (e) {
      return 'error:${e.message ?? e.code}';
    } on MissingPluginException {
      return 'error:插件未注册';
    }
  }

  // 调系统文件选择器把图片字节保存到本地，返回 ok / cancelled / error:xxx
  static Future<String> saveImage(Uint8List bytes, String filename) async {
    try {
      final r = await _ch.invokeMethod<String>('saveImage', {
        'bytes': bytes,
        'filename': filename,
      });
      return r ?? 'unknown';
    } on PlatformException catch (e) {
      return 'error:${e.message ?? e.code}';
    } on MissingPluginException {
      return 'error:插件未注册';
    }
  }

  // 用户取消返回 null
  static Future<String?> importText() async {
    try {
      return await _ch.invokeMethod<String>('importText');
    } on PlatformException catch (e) {
      throw NativeException(e.message ?? '读取文件失败');
    } on MissingPluginException {
      throw NativeException('插件未注册');
    }
  }

  // ---------- 日历提醒 ----------

  // 用新的日程列表整体替换旧日程；返回实际排好的条数，负数是原生错误码
  static Future<int> syncCalendarReminders(String json) async {
    try {
      final r = await _ch.invokeMethod<int>('calendarSync', {'json': json});
      return r ?? -3;
    } catch (_) {
      return -3;
    }
  }

  static Future<bool> calendarPermission() async {
    try {
      return await _ch.invokeMethod<bool>('calendarPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  // granted / denied / busy
  static Future<String> requestCalendarPermission() async {
    try {
      final r = await _ch.invokeMethod<String>('calendarRequestPermission');
      return r ?? 'denied';
    } catch (_) {
      return 'denied';
    }
  }

  static Future<void> openCalendarSettings() async {
    try {
      await _ch.invokeMethod<void>('calendarOpenSettings');
    } catch (_) {}
  }

  // 账号绑定用的设备号；取不到时返回空串，由调用方退回本机生成的 id
  static Future<String> deviceId() async {
    try {
      final r = await _ch.invokeMethod<String>('deviceId');
      return r?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }
}
