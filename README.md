# Maple Code Privacy Build

基于 [FengQiuFQ/Maple_Code](https://github.com/FengQiuFQ/Maple_Code) 的个人隐私构建。通过补丁维护差异，定时跟随上游正式版本，使用本仓库固定证书签名。

## 安装与更新

- 支持 Android 13 及以上、ARM64 设备。
- 正式包位于 [Releases](https://github.com/mixedscene/MapleCode-Privacy-Build/releases)。草稿仅维护者可见，不会进入客户端更新。
- 本仓库的后续包保持同一签名，并保证正式更新的 versionCode 递增。上游官方包使用不同签名，不能据上游的升级说明推断可直接覆盖安装本仓库版本。
- 应用在启动时及「关于」页检查本仓库的更新清单：`releases/latest/download/update.json`。

## 隐私改动范围

1. 不初始化 Maple_AI 账户，不恢复账户会话；账户状态从未登录开始。
2. 停用 T3 前台调用、心跳、启动弹窗及 T3 更新查询。
3. 移除内置 Maple_AI 模型服务商、主要登录引导、生图 Maple 区块和部分品牌外链；保留用户自行配置模型与 API Key 的能力。
4. 更新清单指向本仓库；保留上游下载器的 GitHub 加速镜像回退，网络不通时清单和安装包可能经过第三方镜像。

这些补丁针对 Maple_AI / T3 集成。用户配置的模型、插件市场、浏览器、软件包下载和更新服务仍会按相应功能联网。账户与 T3 模块源码仍保留，通过切断入口停用；静态检查不替代真机网络验证。

## 构建与验证

`.github/workflows/build.yml` 每 6 小时检查上游标签。手动运行可指定版本、重打包和草稿模式；手动运行默认草稿，非默认分支只能生成草稿。

流程依次执行：脚本回归测试 → 检出上游 → `git am --3way` 应用补丁 → 隐私检查 → 更新器单元测试 → Release 构建 → 证书、版本与 APK 校验 → 发布 APK 和 `update.json`。更新器测试报告会作为 Actions Artifact 保存。

- 构建工具：上游的 JDK 25、Android SDK 37.2、Gradle Wrapper。
- 签名 Secrets：`KEYSTORE_B64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD`。必须持续使用原证书。
- 仓库变量 `SIGNING_CERT_SHA256`：预期证书指纹。
- 仓库变量 `RELEASE_AS_DRAFT=true`：让定时构建也停留在草稿。恢复自动正式发布时删除此变量或设为 `false`。
- 草稿验证：真机安装、从本仓库旧版覆盖升级、启动与检查更新、账户/T3 网络行为。验证后手动发布草稿，客户端才会看到。

## 补丁维护

- `patches/BASE` 记录补丁生成基线；只要三方合并通过，不必随每个上游版本改写。
- `scripts/apply-patches.sh <上游源码目录>` 应用补丁。
- `scripts/privacy-guard.sh <已打补丁源码>` 检查固定断言及逐条引用基线。基线忽略行号和首尾空白，保留文件、代码内容及重复次数；新增或替换引用会失败，删除引用不阻塞。
- `patches/guard-allowlist.txt` 仅放行三个已审核文件中对 `rememberRetained` 的完整导入行，不放行整个账户包。
- 人工确认新引用后才运行 `scripts/privacy-guard.sh <源码> --update-baseline` 并审核差异；固定断言失败时不会覆盖基线。
- 补丁冲突或需修改源码时，按 `scripts/refresh-patches.sh` 顶部说明重做并导出补丁。导出包含更新器测试补丁。
- 本地脚本检查：`bash -n scripts/*.sh`、`python3 scripts/test-privacy-guard.py`。

## 版本内容与源码

见 [上游版本更新摘要](docs/UPSTREAM_CHANGES.md)。Release 会记录上游源码提交、隐私构建提交及补丁主题，便于复核。上游许可证与第三方声明由补丁后的原工程保留。
