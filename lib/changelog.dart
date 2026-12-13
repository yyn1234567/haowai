// 关于页的更新日志，不显示当前版本
class ChangelogEntry {
  const ChangelogEntry(this.version, this.notes);

  final String version;
  final String notes;
}

const appChangelog = <ChangelogEntry>[
  ChangelogEntry(
    '2.0.2',
    '优化启动速度\n重做标题指引\n云端公告可在线编辑\n新增同步状态面板\n修复改同步范围后公告游离云端的问题',
  ),
  ChangelogEntry(
    '2.0.1',
    '新增公告转存逻辑\n新增隐藏页\n更改引导页显示时机\n优化登录逻辑和UI\n优化群组申请逻辑\n添加仓库入口\n修复同步bug\n修复日历权限跳转问题',
  ),
  ChangelogEntry('2.0.0', '加入班级列表，添加群组管理'),
  ChangelogEntry('1.9.3', '优化数据去重逻辑\n清理死代码\n移端口防apk泄露'),
  ChangelogEntry('1.9.2', '修复了已知的bug\n优化数据同步逻辑'),
  ChangelogEntry('1.9.1', '补充同步状态\n移除多余的说明文案\n允许为删除、编辑操作设定默认值'),
  ChangelogEntry('1.9.0', '首页分“我的”和“云端”，重写冲突，删除和覆盖逻辑，更加符合逻辑了\n优化提醒的全局重写为增量同步'),
  ChangelogEntry('1.8.2', '现在删除公告可以选择保留云端\n优化了使用体验'),
  ChangelogEntry(
    '1.8.1',
    '新增首页弹窗\n删除手动排序避免自动排序混乱\n手动接收状态允许忽略接收到的公告\n新增运行日志\n修改提醒权限显示方式\n去除没必要的清理缓存选项',
  ),
  ChangelogEntry('1.8.0', '全面后端迁移至cloudflare，提高数据安全性和稳定性'),
  ChangelogEntry('1.7.1', '全局细节优化和UI升级'),
  ChangelogEntry('1.7.0', '全局修复优化\n修复同步可靠性\n提高发布安全性'),
  ChangelogEntry(
    '1.6.1',
    '将追踪功能拆成置顶和提醒，并允许对多时间多次数的提醒设置\n移除不好用的“提醒默认值”设置\n允许删除公告时选择“保留本地”\n4.去除从设置页返回主页的一次无效同步',
  ),
  ChangelogEntry(
    '1.6.0',
    '升级“公共频道”为“共享看板”，留出本地隐私空间，同时设置连接公钥以提高数据传输安全性\n允许可选择式的接收服务器公告，自己发布的公告将优先存于本地，并按需上传至服务端\n修复了系统日程丢失的bug，现在提醒功能应该能正常运行了\n重排了时间和链接的添加按钮，优化使用体检',
  ),
  ChangelogEntry('1.5.3', '优化了显示逻辑'),
  ChangelogEntry('1.5.2', '修复了1.5.1修出的bug\n彻底修复了滚动问题\n修复了排序同步方向反了的问题'),
  ChangelogEntry('1.5.1', '美化了弹窗样式\n扩展提醒自定义时间范围\n优化正文折叠样式'),
  ChangelogEntry(
    '1.5.0',
    '新增公告追踪与系统日历提醒\n新增更多个性化设置\n整理分块设置页使之更整齐\n支持公告多链接\n微调了控件颜色',
  ),
  ChangelogEntry(
    '1.4.2',
    '修复了滚动行为异常的bug\n修复了多个时间段不完整显示的bug\n优化了控件显示\n显式并优化了备份选项',
  ),
  ChangelogEntry('1.4.1', '显式历史备份，允许从端手动备份、恢复数据\n优化控件样式\n优化按钮布局'),
  ChangelogEntry('1.4.0', '新增公告变化状态显示\n新增公告完成选项\n支持公告多时间\n新增服务器状态查询'),
  ChangelogEntry('1.3.1', '微调了界面布局\n改安装包为单框架，大幅降低应用体积'),
  ChangelogEntry(
    '1.3.0',
    '扩充公告附加项目\n优化时间显示方式\n补充图片缓存\n优化状态栏过渡\n修复相对日期显示有误的bug',
  ),
  ChangelogEntry('1.2.2', '新增预览页\n新增图片放大逻辑\n新增识别链接跳转功能'),
  ChangelogEntry('1.2.1', '优化缓存方式\n新增下载图片选项\n简化导出文件样式'),
  ChangelogEntry(
    '1.2.0',
    '新增公告状态显示\n扩展公告时间段的选择\n新增公告可附加图片\n新增导入/导出选项\n新增深色模式\n新增缓存清理功能',
  ),
  ChangelogEntry('1.1.2', '整理代码注释'),
  ChangelogEntry('1.1.1', '更换图标\n优化界面显示'),
  ChangelogEntry('1.1.0', '内置自动更新\n新增状态栏，设置页\n新增离线缓存\n修复排序反了的bug'),
  ChangelogEntry('1.0.0', '初版'),
];
