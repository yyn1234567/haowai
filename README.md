# 号外（客户端）

寝室共用的公告板，Flutter 客户端。服务端代码不在本仓库。

## 构建

```powershell
flutter pub get
flutter test
flutter build apk --release --target-platform android-arm64 `
  --dart-define=APP_KEY=<服务端访问 key>
```

- 签名配置放在 `android/key.properties`（不要提交）。
- 默认服务端地址是 `https://api.yyn123.cn`，可用 `--dart-define=SERVER=...` 覆盖。
- `test/live` 是真实网络测试，默认跳过；需要 `--dart-define=LANZOU_URL=... --dart-define=LANZOU_PASS=...`。

## 许可

MIT
