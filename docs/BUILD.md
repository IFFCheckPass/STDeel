# BUILD.md — 思谛 STDeel 编译 / 打包 / 发布记录与指南

> 本文件由 AGENTS.md 规则驱动：**每次成功编译后，将一整套环境准备与编译过程
> （工具链/依赖/签名/构建/上传命令）写入本文，以备下次使用**，并随仓库同步 `main`。
> 最新一次成功的构建过程见底部「累计记录」。

## 当前构建与发布流程（v0.10.2 起：双端 CI）

> 历史手工流程保留在下方「累计记录」中；日常发布只走以下 CI 流程。

### Android（GitHub Actions）
- 工作流：`.github/workflows/build-android.yml`
- 触发：推送 `v<版本号>` tag（或手动 `workflow_dispatch`）
- 签名：Secrets `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEY_PROPERTIES_BASE64` 解码到 `android/`，
  注入 `signingEnabled=true` 后执行 `flutter build apk --release`
- 校验：`apksigner` 断言 `v1=false`、`v2=true`、`v3=false`、证书 SHA-256 `ed7379e8…bf933`、
  且无 `META-INF/*.RSA`
- 产物：`app-<版本号>.apk` → `gh release upload v<版本号> --clobber`

### Windows（GitHub Actions）
- 工作流：`.github/workflows/build-windows.yml`（`feature/windows-support` 分支）
- 触发：push 到 `feature/windows-support`
- 产物：`stdeel-setup-<版本号>.exe` → 同 tag `--clobber`

### 发布顺序
1. 改版本号（`pubspec.yaml` + 设置页角标）→ commit / push `main`
2. `git tag v<版本号> && git push origin v<版本号>` → 触发 APK 构建
3. 将 `main` 文件同步到 `feature/windows-support` 并 push → 触发 exe 构建
4. `gh release view v<版本号> --json assets` 确认双端产物齐全

## 一、环境准备（首次一次性）

### 1.1 Flutter SDK
- 本仓库 `.metadata` 记录的 Flutter revision：`4cf24164269a5ebf0c16a028a00727d0e77bbb05`（stable）。
- `pubspec.yaml` 要求 `flutter >= 3.44.0`，Dart SDK `>=3.5.0 <4.0.0`。当前依赖锁文件要求 Flutter 3.47.0 及以上，推荐使用与 CI 相同的 3.47.1。
- 安装（无 Flutter 时）：
  ```bash
  cd /opt
  curl -L -o flutter.tar.xz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz
  tar -xf flutter.tar.xz -C /opt
  export PATH="/opt/flutter/bin:$PATH"
  flutter config --no-analytics
  ```

### 1.2 Android SDK
- `ANDROID_HOME=/opt/android`。
- 安装 cmdline-tools 后用 `sdkmanager` 安装：`platform-tools`、`platforms;android-<compileSdk>`、`build-tools;36.0.0`、所需 NDK。
- 接受许可：`yes | sdkmanager --licenses`。

### 1.3 Java / Gradle
- 本项目要求 JDK 17（`android/gradle.properties` 已固定 `org.gradle.java.home=.../java/17.0.2`）。
- Gradle 8.x（本机 8.14.5）。

### 1.4 网络（受限容器）
- 受限容器通过代理 `http://127.0.0.1:18080`（环境变量 `HTTP(S)_PROXY`）；该代理**不再写入仓库**，由 `scripts/build-release.sh` 在代理端口可达时临时注入 `android/gradle.properties`，构建后还原。CI 不注入。
- 注意：`storage.googleapis.com` 大文件下载可能很慢（受容器限速）；如中断可用 `curl -C -` 续传。

## 二、构建与发布流程

```bash
scripts/build-release.sh              # 一键：环境→签名→构建→上传→回写本文
```

等价手动步骤：
```bash
# 1) 取签名文件（仅构建用，不并入 main）
git checkout feature/signing-config -- android/upload-keystore.jks android/key.properties

# 2) 在 android/app/build.gradle.kts 的 buildTypes.release 临时启用签名并构建
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter build apk --release

# 3) 产物改名为 app-<版本号>.apk 并上传
cp build/app/outputs/flutter-apk/app-release.apk app-<版本号>.apk
# 版本 >=1.0.0 且为 a.b.0 → Release；否则 Pre-Release
gh release create v<版本号> [--prerelease] --repo IFFCheckPass/STDeel-Android app-<版本号>.apk

# 4) 清理签名文件并恢复 build.gradle.kts，保持 main 干净
rm -f android/upload-keystore.jks android/key.properties
```

## 三、累计记录

### v0.5.1（✅ 已成功编译并发布）
- **工具链（本沙箱 / Linux x64）**：
  - Flutter **3.47.1**（stable，revision `6655482ec0`）/ Dart **3.13.1**
  - Gradle **9.3.1**（本仓库 wrapper 指定；AGP 9.1.0 需 Gradle 9）
  - AGP **9.1.0**、Kotlin **2.4.0**（`android/settings.gradle.kts` 内已固定）
  - JDK **17**（`android/gradle.properties` 固定 `org.gradle.java.home=.../java/17.0.2`）
  - Android SDK：compileSdk=36、minSdk=24、targetSdk=36、build-tools 36.0.0、**NDK 28.2.13676358**（Flutter 3.47 默认，来自 flutter_tools `gradle_utils.dart`）
- **关键：出国源极慢（~70-150KB/s），务必用国内镜像**：
  - Flutter SDK / 引擎产物：`FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter`
  - pub 依赖：`PUB_HOSTED_URL=https://pub.flutter-io.cn`
  - Android SDK 压缩包（dl.google.com）替换为：`https://mirrors.cloud.tencent.com/AndroidSDK/<archive>`
  - Gradle 发行包：`https://mirrors.cloud.tencent.com/gradle/gradle-9.3.1-bin.zip`
  - Maven 依赖：项目 `android/settings.gradle.kts` 已用阿里云 `maven.aliyun.com/repository/{google,central,gradle-plugin}`
- **Android SDK 安装关键点**：
  - `platform-tools`、`platforms;android-36`、`build-tools;36.0.0`、`ndk;28.2.13676358` 从 Tencent 直下 zip 解压到对应目录（不要去用 sdkmanager，它走 dl.google 慢）。
  - 版本与 zip 文件名映射见 Google `repository2-3.xml`（Tencent 也镜像该 xml）。
  - 用 `yes | sdkmanager --licenses` 接受许可。
- **耗时**：源码已就绪（任务1~5、6 已修），仅补编译；`flutter build apk --release` Gradle 阶段约 **756s**（首次含 AGP/Kotlin/原生 sqlite 编译）。产物 **app-release.apk 67.7MB**。
- **签名**：从 `feature/signing-config` 分支仅取 `upload-keystore.jks` + `key.properties` 到工作区（不并入 main），临时在 `app/build.gradle.kts` 启用 release 签名；构建后恢复、删除密钥文件。校验 SHA-256 `ed7379e8...`。
- **发布**：`gh release create v0.5.1 --prerelease`（0.5.1 < 1.0.0 → Pre-Release），产物 `app-0.5.1.apk`。
  - 链接：https://github.com/IFFCheckPass/STDeel-Android/releases/tag/v0.5.1

### v0.5.1 re-build（✅ 增量重打包——单纯补打 de8e087 两处编译修复）
- 场景：`v0.5.1` 首次发布后，`main` 又新增 `de8e087`（修复知识点分学科两处编译错误 + 补文档）。本次**在不改版本号**的前提下基于当前 `main` 重新打包，`gh release upload v0.5.1 --clobber` 覆盖发布产物。
- 签名切换：在 `android/app/build.gradle.kts` 增加 `signingConfigs.release`（读 `android/key.properties`），`buildTypes.release.signingConfig` 改为按 `project.hasProperty("signingEnabled")` 选择；构建命令加 `-PsigningEnabled` 启用。**必须**在文件顶部 `import java.util.Properties`，否则 Kotlin 脚本 `Unresolved reference 'Properties'`。
- 构建：`flutter build apk --release -PsigningEnabled`，Gradle 阶段 **47.8s**（增量热缓存，非首次 756s）。产物 67.7MB。
- 校验：`apksigner verify --print-certs` → SHA-256 `ed7379e8...`（与首发一致）。`gh release upload v0.5.1 app-0.5.1.apk --clobber`。
- 收尾：`git checkout -- android/app/build.gradle.kts` 还原，删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.5.1.apk`，保持 `main` 干净。

### v0.5.5（✅ 已成功编译并发布）
- 版本：`pubspec.yaml version: 0.5.5+11`；`settings_screen.dart` 底部文案 `v0.5.5`。
- **关键新增依赖**：`file_picker ^8.0.0`（选 PDF/Word）、`pdfx ^2.11.0`（PDF 渲染为图片、docx 解压提取文本）、`archive ^3.6.0`。
- **⚠️ compileSdk 36 强制覆盖（本次新增的重要坑）**：
  - 报错：`:file_picker:checkReleaseAarMetadata` — `flutter_plugin_android_lifecycle` 要求依赖方 compileSdk>=36，而 `file_picker` 固定 `compileSdk 34`。
  - 直接用根 `android/build.gradle.kts` 的 `subprojects { afterEvaluate { ... compileSdk = 36 } }` 会抛 `Cannot run Project.afterEvaluate when the project is already evaluated`（Flutter Gradle 插件重入求值导致），且载入时 `plugins.withId` 的扩展配置会被插件自带 `android { compileSdk = 34 }` 覆盖。
  - **有效方案**：直接改 pub-cache 里插件源码：
    ```bash
    sed -i 's/compileSdk 34/compileSdk 36/' /root/.pub-cache/hosted/pub.flutter-io.cn/file_picker-8.3.7/android/build.gradle
    ```
    本次仅 `file_picker` 依赖 lifecycle 报了错；`flutter_local_notifications/pdfx/jni*` 虽也固定更低 SDK 但无该依赖，无需改。
- **构建**：`flutter build apk --release -PsigningEnabled`，Gradle 阶段 **115.7s**（增量）。产物 **app-release.apk 68.0MB**。
- **签名**：与 v0.5.1 相同证书，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`（`apksigner verify --print-certs`）。产物改名 `app-0.5.5.apk`。
- **代码同步**：先 `git push` 源码到 `main`（commit `8ff2471`），再 `gh release create v0.5.5 --prerelease app-0.5.5.apk`（0.5.5 < 1.0.0 → Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel-Android/releases/tag/v0.5.5
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.5.5.apk`，保持 `main` 干净。

### v0.6.0（✅ 已成功编译并发布）
- 版本：`pubspec.yaml version: 0.6.0+12`；`settings_screen.dart` 底部文案 `v0.6.0`。
- **功能**：对齐后端 `PUT /users/api-key` 批量契约（发送 `{user_id, api_keys:[{api_key,name,enabled}]}`，全量覆盖该用户所有 key）。
- **环境笔记（本沙箱重置后）**：
  - 工具链目录：`/opt/flutter`（3.47.1 stable）、`/opt/android`（compileSdk 36、build-tools 36.0.0、NDK 28.2.13676358）。JDK 17 位于 `/root/.local/share/mise/installs/java/17.0.2`。
  - 构建前必须显式设置环境变量（否则命中 mise shim 的 JDK25）：`export ANDROID_HOME=/opt/android; export JAVA_HOME=$(dirname $(dirname $(readlink -f $(which java17 2>/dev/null))))`，并用 miseshims 之外的 JDK17 `java`。本环境用：`export PATH=/opt/flutter/bin:/root/.local/share/mise/installs/java/17.0.2/bin:$PATH`，再 `unset _MISE_SESSION`。
- **⚠️ Gradle daemon 锁（新坑）**：
  - 报错：`Timeout waiting to lock journal cache (/root/.gradle/caches/journal-1). Owner PID <残留>`。
  - 原因：上次构建留下的残留 Gradle/Java 进程（旧 PID）未退出，占用 journal 锁。构建命令 `flutter build apk --release -PsigningEnabled` 使用 `| tail` 时会先启动 daemon，若上轮进程未清，daemon 间会互锁。
  - 处理：`ps aux | grep -iE 'gradle|GradleDaemon'` 找到残留 PID，`kill -9 <pid>` 全部清掉；Gradle daemon 对锁超时约 1 分钟后报错。清理后重建即可。
- **⚠️ 旧 KGP 插件与 Gradle 9.3.1 不兼容（本次新增的重要坑）**：
  - 报错：`:app:compileReleaseJavaWithJavac` — `GeneratedPluginRegistrant.java:49 cannot find symbol class PackageInfoPlugin`。
  - 原因：App 用 AGP 9.1.0/ Kotlin 2.4.0/ Gradle 9.3.1（Flutter 3.47 模板）；而插件 `package_info_plus` 8.3.1 内置 `kotlin-gradle-plugin:1.7.22` + AGP 8.3.1，KGP 1.7.22 在 Gradle 9 下编译 Kotlin 不产出 class（其 AAR 存在但 `classes=0`），导致 registrant 引用的类缺失。同批 `pdfx` 用 KGP 1.9.23 可正常编译。
  - 修复：把 pub-cache 插件 build.gradle 的 Kotlin/AGP 提到与 pdfx 一致（已验证能在 Gradle 9 下编译）：
    ```bash
    sed -i "s/kotlin_version = '1.7.22'/kotlin_version = '1.9.23'/" $P/package_info_plus-8.3.1/android/build.gradle
    sed -i "s#com.android.tools.build:gradle:8.3.1#com.android.tools.build:gradle:8.5.2#" $P/package_info_plus-8.3.1/android/build.gradle
    ```
    本环境 pub-cache 在 `/root/.pub-cache/hosted/pub.dev/`（以 `.dart_tool/package_config.json` 的 rootUri 为准）。
  - file_picker 的 compileSdk：本次路径是 `pub.dev` 副本（v0.5.5 记的是 `pub.flutter-io.cn`），同样 `sed -i 's/compileSdk 34/compileSdk 36/' .../file_picker-8.3.7/android/build.gradle`。
- **构建**：`flutter build apk --release -PsigningEnabled`，增量 Gradle 阶段约 **68s**（前两次因锁/KGP/file_picker 先后失败，清理更正后续传成功）。产物 **app-release.apk 68.3MB**。
- **签名**：从 `feature/signing-config` 取 `upload-keystore.jks`+`key.properties`（不并入 main）；`apksigner verify --print-certs` SHA-256 `ed7379e8...`（与历史一致）。产物改名 `app-0.6.0.apk`。
- **发布**：先 `git push` 到 `main`（commit `1e16c5b`），再 `gh release create v0.6.0 --prerelease app-0.6.0.apk`（0.6.0 < 1.0.0 → Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel-Android/releases/tag/v0.6.0
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/app-0.6.0.apk`，保持 `main` 干净。

### v0.6.1（✅ 已成功编译并发布）
- 版本：`pubspec.yaml version: 0.6.1+13`；`settings_screen.dart` 底部文案 `v0.6.1`。
- **功能**：解题（`AiService.callModelStream`→`_runStream`）请求体**不再发送 `temperature`**，且不固定 `top_p`/`n`/`presence_penalty`，全部由 AI API 端默认决定。删除未用的 `AiConfig.retryTemperature`。`generateRaw`（文档拆分，非解题）与 `testConnection`（连通性 ping）保持各自固定参数不变。
  - 改动点：`lib/services/ai_service.dart`（删 temperature 参数+字段）、`lib/config/ai_config.dart`（删 retryTemperature）。
- **环境重建成套记录（本沙箱 /opt 被清空后的完整恢复）**：
  - Flutter 3.47.1：腾讯云镜像下载 `https://mirrors.cloud.tencent.com/flutter/.../flutter_linux_3.47.1-stable.tar.xz`（约 1.5GB，比 storage.googleapis.com 快非常多），解压到 `/opt/flutter`，并 `git config --global --add safe.directory /opt/flutter` 消除 dubious ownership 报错。
  - Android SDK：从 `https://mirrors.cloud.tencent.com/AndroidSDK/` 下载 platform-36、build-tools、platform-tools、NDK r28c、cmake 各 zip 解压到 `/opt/android/{platforms,build-tools,platform-tools,ndk,cmake}`。注意 build-tools zip 内层多一层 `android-16/`、NDK zip 内层 `android-ndk-r28c/`。
  - 依赖：`export FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter; export PUB_HOSTED_URL=https://pub.flutter-io.cn`；本项目本次 pub-cache 落在 `/root/.pub-cache/hosted/pub.flutter-io.cn/`。
- **⚠️ compileSdk 统一到 36（本沙箱重建后一次到位）**：
  - 腾讯镜像没有基础 `platforms;android-34`（只有 ext 包，不含 android.jar），所以不能靠安装 34/35，而是把插件 compileSdk 统一抬到 36。受影响插件：`flutter_local_notifications`(34)、`package_info_plus`(34)、`pdfx`(35)、`sqlite3_flutter_libs`(35)、`jni`(1.0.0 & 1.0.3, 35)、`jni_flutter`(1.0.1 & 1.0.3, 35)、`file_picker`(34)。均在各自 `android/build.gradle` 用 `sed` 改到 36。
  - KGP 补丁同 v0.6.0（package_info_plus 1.7.22→1.9.23、AGP 8.3.1→8.5.2，否则类不产出）。
  - **License hash 必需正确**：`/opt/android/licenses/android-sdk-license` 必须写标准 hash（`24333f8a...` + `850de8a1`，每行一个），否则 Gradle 报 `License for package not accepted` 并尝试联网装缺失 platform。
- **⚠️ 打包 OOM（新/复发）**：`gradle.properties` 的 `-Xmx1280m` 在整链编译时堆不足，产生 `java_pid*.hprof`。改为 `-Xmx2048m -XX:MaxMetaspaceSize=512m -XX:ReservedCodeCacheSize=128m`（仍保留 `-XX:-UseContainerSupport` 规避 JDK17 cgroup NPE）后成功。报错前先 `rm -f android/java_pid*.hprof`。
- **构建**：`flutter build apk --release -PsigningEnabled`，Gradle 阶段 **120.8s**（含原生编译缓存重建）。产物 **app-release.apk 68.3MB**。
- **签名**：`apksigner verify --print-certs` → STDeel，SHA-256 `ed7379e8...`（与历史一致）。产物改名 `app-0.6.1.apk`。
- **发布**：先 `git push` 到 `main`（commit `3933a67`），再 `gh release create v0.6.1 --prerelease app-0.6.1.apk`（0.6.1 < 1.0.0 → Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel-Android/releases/tag/v0.6.1
- 收尾：删除 `/tmp/app-0.6.1.apk`，保持 `main` 干净。

### v0.6.2（✅ 已成功编译并发布）
- 版本：`pubspec.yaml version: 0.6.2+14`；`settings_screen.dart` 底部文案 `v0.6.2`。
- **功能**：
  1. **故障码记录**（新文件 `lib/services/fault_log_service.dart`）：AI 调用 / GitHub 更新 / 更新下载等故障时自动记录「来源、时间、HTTP 状态码、中文概要」，SharedPreferences 持久化（上限 50 条），`ChangeNotifier` 供 UI 刷新。
  2. 设置页新增「故障码记录」玻璃卡片：查看最近 8 条、一键复制全部、清空记录（`_FaultLogTile` / `_copyFaultLogs` / `_clearFaultLogs`）。
  3. 故障码提示统一为中文：`ai_service.dart` 新增 `_zhHttpMessage`、`update_service.dart` 新增 `_zhGithubMessage` / `_zhDownloadMessage`，屏蔽英文原返回。
  4. **修复 GitHub 更新 403/404**：改用 `/releases` 列表接口（替代 `/releases/latest`，后者对"仅有 pre-release"的仓库返回 404）+ 显式 `User-Agent`（修复 403/限流）。
  5. `app.dart` 注入 `Provider<FaultLogService>`。
- **⚠️ 网络受限容器（本沙箱）关键修复：`dl.google.com` TLS 握手失败不可达**：
  - 项目原 `android/settings.gradle.kts`、`android/build.gradle.kts` 的 `google()`/`mavenCentral()` 回退会去连 dl.google.com → 报 `Could not get resource 'https://dl.google.com/...gradle-8.5.2.pom' ... Remote host terminated the handshake`。
  - 处理：根 `settings.gradle.kts`/`build.gradle.kts` **删除 `google()` 与 `mavenCentral()` 回退**，仅保留 `maven.aliyun.com/repository/{google,central,gradle-plugin}` + `gradlePluginPortal()`；并对 pub-cache 里 10 个插件的 `android/build.gradle` 用 `sed` 把 `google()`→`maven { url 'https://maven.aliyun.com/repository/google' }`、`mavenCentral()`→`.../central`（涉及 file_picker、flutter_local_notifications、google_mobile_ads、jni、jni_flutter、package_info_plus、pdfx、sqlite3_flutter_libs）。
- **环境重建（/opt 又被清空**，与 v0.6.1 相同）：Flutter 3.47.1（腾讯镜像 `/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz`，约 1.5GB）装到 `/opt/flutter`，需 `git config --global --add safe.directory /opt/flutter`；Android SDK 各组件 zip 从 `https://mirrors.cloud.tencent.com/AndroidSDK/` 下载并解压到 `/opt/android`（platform-36_r02.zip→platforms/android-36、build-tools_r36_linux.zip→build-tools/36.0.0、platform-tools 注意 zip 内层多套一层需拍平、NDK r28c→ndk/28.2.13676358、cmake-3.22.1 内层为扁平需要放进版本目录）。license 文件写标准 hash；JDK17 在 `/root/.local/share/mise/installs/java/17.0.2`。
- **构建**：`flutter build apk --release -PsigningEnabled`，首跑 Gradle 下载依赖约 3m20s（网络错误后被镜像修复），再跑因修复 Dart 类型错误重跑约 **466.8s**。产物 **app-release.apk 68.4MB**。
- **⚠️ Dart 编译错误（本次新增）**：`update_service.dart` 拉取 `/releases` 列表时 `it` 是 `Map<dynamic,dynamic>`，赋给 `Map<String,dynamic>? chosen` 报类型错；改为 `chosen = Map<String, dynamic>.from(it)` 修复。
- **签名**：`apksigner verify --print-certs` → STDeel，SHA-256 `ed7379e8...`（与历史一致）。产物改名 `app-0.6.2.apk`。
- **发布**：先 `git push` 到 `main`（commit `7b49239`），再 `gh release create v0.6.2 --prerelease ... /tmp/app-0.6.2.apk`（0.6.2 < 1.0.0 → Pre-Release）。产物 SHA-256 `c43e59ae...`。
  - 链接：https://github.com/IFFCheckPass/STDeel-Android/releases/tag/v0.6.2
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/app-0.6.2.apk`，保持 `main` 干净。

### v0.7.0（✅ 已成功编译并发布）
- 版本：`pubspec.yaml version: 0.7.0+17`；`settings_screen.dart` 底部文案与更新卡片均 `v0.7.0`。
- **功能**：
  1. **答案库"卷次+题号"认领**（schema v7：新增 `answer_papers` 表，`answer_library` 加 `paper_id`/`question_no`，无题干条目 question_text/hash 允许为空）——解决教辅/往年卷子答案只有题号无题干的匹配问题；导入答案册时弹窗命名卷次，按"卷次+题号"入库。
  2. **解题流程优化**（`solve_provider.dart`）：轻量拆题 → 卷次识别/逐题匹配 → 未命中才调用 AI 解题，减少 token 消耗。
  3. **数据同步修复**（B1-B4）：上传解析后端 id 写回 `remoteId`（`backend_api.uploadSolveRecord`/`solve_record_dao.setRemoteId`）、反馈与删除改用 `remoteId`、下拉同步反馈缺省值处理。
  4. **重答不再整图重发**：`_solveText` 新增 `attachImage` 参数，`retry` 传 `attachImage:false`。
  5. **知识点雷达图聚合 + AI 整理**（`knowledge_screen.dart`）。
  6. **当次解题题号 vs 内部序号**：`solve_result.dart` 新增 `sessionNo`。
  7. **故障码 429 带模型组合信息**（`ai_service.dart`/`failover_manager.dart`）。
- **环境/构建备注（本沙箱）**：
  - 本次 `/opt/android` 仅有 platforms 35/36，Gradle 自动在线安装 platform-34（revision 3）完成编译。
  - **⚠️ file_picker compileSdk 34 不匹配**：报 `:file_picker:checkReleaseAarMetadata — flutter_plugin_android_lifecycle 要求依赖方 compileSdk>=36`。根 build.gradle.kts 的 `subprojects` 强制方案无效（`Cannot run afterEvaluate when already evaluated` / 插件自带 `compileSdk 34` 会覆盖），**有效方案仍是直接改 pub-cache 插件源码**：
    ```bash
    sed -i 's/compileSdk 34/compileSdk 36/' /root/.pub-cache/hosted/pub.dev/file_picker-8.3.7/android/build.gradle
    ```
- **构建**：`flutter build apk --release -PsigningEnabled`，两次失败（file_picker compileSdk）后第三次 Gradle 阶段约 **197.6s** 成功。产物 **app-release.apk 68.6MB**。
- **签名**：`feature/signing-config` 取 `upload-keystore.jks`+`key.properties`（不并入 main）。产物改名 `app-0.7.0.apk`，SHA-256 `9e3c4eed6a281e7f80a2cfa2069424bace0ee4f35377e3164b70f19cdec4b9ad`。
- **发布**：`gh release create v0.7.0 --prerelease ... app-0.7.0.apk`（0.7.0 < 1.0.0 → Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.0
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.7.0.apk`，保持 `main` 干净。

### v0.7.1（✅ 已成功编译并发布，小版本更新：0.7.0 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.1+18`；`settings_screen.dart` 底部文案与更新卡片均 `v0.7.1`。
- **本次功能**：
  1. 内置字体 `assets/fonts/HarmonyOS_Sans_SC_Medium.ttf`（HarmonyOS Sans SC Medium，开源免费商用），`pubspec.yaml` 注册 + `glass.dart` 主题 `fontFamily`，安卓 / Windows 双端统一（桌面端 Flutter 同样从 assets 加载字体）。
  2. Windows 窗口标题 `windows/runner/main.cpp` 改 `\u601D\u8C16`（思谛）；应用图标用安卓端 `assets/icon/app_icon.png` 重新生成多尺寸 `app_icon.ico`（PIL，16~256px）。
  3. 更新语义清理：`update_service.dart`/`settings_screen.dart`/`MainActivity.kt` 的 apk 字段与方法统一为 `pkg`/`installPackage`（MethodChannel 方法名同步改 `installPackage`，双端必须一致）。
- **环境/构建备注（本沙箱 /opt 全新，SDK 重建）**：
  - Flutter 3.47.1 位于 `/opt/flutter`（已存在）；Android SDK 需自装：cmdline-tools + `platforms;android-36` + `build-tools;36.0.0` + `platform-tools`，Gradle 会按需自动安装 platform-34/35 与 NDK 28.2.13676358、CMake（license 需预先 `yes | sdkmanager --licenses`）。
  - `ANDROID_HOME=/opt/android-sdk`；`android/gradle.properties` 已配 JDK17（`org.gradle.java.home`）与受限容器参数（daemon=false、workers.max=1、kotlin in-process）。
  - **⚠️ 首次构建 Gradle daemon 被杀（OOM）**：容器仅 ~6G 内存无 swap，首跑下载依赖 + 自动装 SDK 平台时 daemon 消失（`Gradle build daemon disappeared`）。处理：`pkill -9 -f GradleDaemon` 清残留，二次构建（依赖已缓存）即成功。
  - **⚠️ file_picker compileSdk 34 不匹配**（老坑复现）：报 `:file_picker:checkReleaseAarMetadata — flutter_plugin_android_lifecycle 要求依赖方 compileSdk>=36`。修复同前：直接改 pub-cache 插件源码（两处都改，pub.dev 与 pub.flutter-io.cn 副本）：
    ```bash
    sed -i 's/compileSdk 34/compileSdk 36/' /root/.pub-cache/hosted/pub.dev/file_picker-8.3.7/android/build.gradle
    sed -i 's/compileSdk 34/compileSdk 36/' /root/.pub-cache/hosted/pub.flutter-io.cn/file_picker-8.3.7/android/build.gradle
    ```
- **构建**：`flutter build apk --release -PsigningEnabled`，前两次失败（OOM / file_picker）后第三次 Gradle 阶段约 **209.6s**。产物 **app-release.apk 74.2MB**（内置字体 +8MB）。
- **签名**：`feature/signing-config`（`git fetch origin feature/signing-config` + `git checkout FETCH_HEAD -- android/upload-keystore.jks android/key.properties`，不并入 main）。`apksigner verify --print-certs` → CN=STDeel（与历史一致）。
- **发布**：先 `git push` 源码到 `main`，再 `gh release create v0.7.1 --prerelease` 并上传 `app-0.7.1.apk` 与 Windows 安装器 `stdeel-setup-0.7.1.exe`（0.7.1 < 1.0.0 → Pre-Release，双端同一 tag）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.1
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/app-0.7.1.apk`，保持 `main` 干净（旧提交 b943b3d 曾误提交过 jks/key.properties，本次随 docs 提交一并从 main 树删除）。

### v0.7.2（✅ 已成功编译并发布，小版本更新：0.7.1 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.2+19`；`settings_screen.dart` 底部文案 `v0.7.2`。
- **本次修复/功能**：
  1. **应用内更新"下载永远卡在 0%"（核心 bug）**：`settings_screen.dart` 的 `_startUpdate` 旧实现先 `await showDialog`（进度对话框只有"取消"能关闭）再执行下载 → **下载代码永远不执行**，进度恒为 0%。重构为：打开对话框的瞬间即后台启动下载（进度实时回填），完成/失败后对话框自动关闭，取消用 `CancelToken` 真正中止。
  2. **下载链路加固**（`update_service.dart`）：下载改用独立客户端（浏览器 UA、`Accept: */*`、无 GitHub API 专属头）、连接超时 10s + `receiveTimeout` 2min + 最多 3 次重试；GitHub 发布资产 302 到 CDN（release-assets.githubusercontent.com）直连偶发挂起，重试显著提升成功率（沙箱实测：三套下载策略经可达网络均 2-3s 下完 74MB）。
  3. **大屏侧边导航**（`home_screen.dart`）：宽度 ≥720dp（平板 / Windows 窗口）时底部 `NavigationBar` 改为左侧 `NavigationRail`（含 Logo leading），小屏保持底部导航；APK 与 EXE 同一代码生效。
- **构建**：`flutter build apk --release -PsigningEnabled`，Gradle 阶段约 **144.6s**（增量热缓存）。产物 **app-release.apk 74.3MB**。
- **签名**：`feature/signing-config` 取 jks/key.properties（不并入 main）；`apksigner verify --print-certs` → CN=STDeel，SHA-256 `ed7379e8...`（与历史一致）。产物改名 `app-0.7.2.apk`。
- **发布**：先 `git push` 源码到 `main`（commit `dd58f16`），Windows 分支 push 触发 Actions 构建安装器；`gh release create v0.7.2 --prerelease` 并上传 `app-0.7.2.apk` + `stdeel-setup-0.7.2.exe`（0.7.2 < 1.0.0 → Pre-Release，双端同一 tag）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.2
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/app-0.7.2.apk`，保持 `main` 干净。

### v0.7.3（✅ 已成功编译并发布，小版本更新：0.7.2 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.3+20`；`settings_screen.dart` 底部文案 `v0.7.3`。
- **本次修复/功能**（对应 App 端故障码：知识点分类时报 `HTTP 400 temperature only 1 is allow`）：
  1. **知识点 AI 整理 temperature 修复**：`ai_service.dart` 的 `generateRaw` 的 `temperature` 改为可选参数（`double? temperature`，`null` 时不发送该字段，由 API 使用默认值，同解题流式做法）；`knowledge_screen.dart` 的 `_aiOrganize` 调用不再传 temperature，避免部分推理模型只允许 `temperature=1` 时报 400。
  2. **故障码记录增强**（`fault_log_service.dart` / `settings_screen.dart` / `ai_service.dart`）：
     - `FaultLog` 新增 `detail` 字段：保存**原始故障返回信息**（API 英文原文 + 模型组合上下文），`toClipboardText()` 复制时输出「单行概要 + 详细：原始信息」，`toJson/fromJson` 同步持久化。
     - 设置页故障码列表点击单条 → 屏幕中间 `AlertDialog` 弹窗显示原始返回信息（`SelectableText` 可选中），提供「复制本条」（复制完整原始信息）与「关闭」。
     - 故障码来源细化到具体功能界面：`AI 调用 · 解题`、`AI 调用 · 知识点整理`、`AI 调用 · 拆题识别`、`AI 调用 · 答案库文档拆分`、`AI 调用 · 获取模型列表`、`AI 调用 · 连通性测试`。
     - 新增 `_zhApiError`：把 API 返回的常见英文错误翻译成中文概要（temperature 不支持、额度不足、API Key 无效、限流、上下文超长、模型不存在、内容被拦截、服务器内部错误等），原文保留在 detail 中。
  3. **同步解题记录补发四色状态**（`sync_service.dart` / `solve_record_dao.dart`，win 端最先出现、安卓同样受影响）：
     - `flushUnsynced` 上行补发 `action_type`（solve/retry/detail/correct/wrong），此前疑问(detail)/重答(retry) 状态在同步时丢失，只发了 `user_feedback`（none/correct/wrong）。
     - 下行 `pullSolveRecords` 兼容 `action_type`/`status`/`user_feedback` 字段名回写本地（`upsertFromBackend` 新增 `actionType` 参数），保留四色标记与反馈状态。
  4. **Windows 端修复**（仅 `feature/windows-support` 分支，见 `docs/BUILD-win.md`）：窗口标题 Unicode 修正（思谖→思谛）、安装器中文化、安装器图标。
- **构建**：`flutter build apk --release -PsigningEnabled`，Gradle 阶段约 **80.6s**（增量热缓存）。产物 **app-release.apk 74.3MB**。
- **签名**：`feature/signing-config` 取 jks/key.properties（不并入 main）；产物改名 `app-0.7.3.apk`。
- **发布**：先 `git push` 源码到 `main`（commit `9494696`，含同步状态修复；角标同步 `efcf1ac`），Windows 分支 push 触发 Actions 构建安装器；`gh release create v0.7.3 --prerelease` 并覆盖上传 `app-0.7.3.apk`（--clobber）+ `stdeel-setup-0.7.3.exe`（0.7.3 < 1.0.0 → Pre-Release，双端同一 tag）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.3
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/app-0.7.3.apk`，保持 `main` 干净。

### v0.6.3（✅ 已成功编译并发布）
- 版本：用户指定为小版本修复，回退到 `pubspec.yaml version: 0.6.3+17`；`settings_screen.dart` 底部文案与更新卡片均 `v0.6.3`。
- **修复应用内更新"未发现任何已发布版本" bug**（`update_service.dart`）：
  - 根因：`checkForUpdate`→`fetchLatest()` 默认 `includePrerelease:false`，会跳过所有 pre-release；而本项目版本号 < 1.0.0 一律发布为 Pre-Release，故更新检查永远选不中任何版本 → 抛"未找到任何已发布版本"。
  - 修复：`checkForUpdate()` 改为 `fetchLatest(includePrerelease: true)`，命中最新 pre-release。
- **构建**：`flutter build apk --release -PsigningEnabled`，Gradle 阶段约 **142.6s**（增量热缓存）。产物 **app-release.apk 68.4MB**。
- **签名**：`feature/signing-config`（已 fetch 远端分支）取 `upload-keystore.jks`+`key.properties`（不并入 main）。产物改名 `app-0.6.3.apk`，SHA-256 `f101ac9c...`。
- **发布**：先 `git push` 源码到 `main`，再 `gh release create v0.6.3 --prerelease app-0.6.3.apk`（0.6.3 < 1.0.0 → Pre-Release）。
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.6.3.apk`，保持 `main` 干净。

### 卷次匹配功能开发（✅ 环境重建 + build_runner 生成通过，未打包 APK）
- **环境重建（本沙箱 /opt 又被清空，仅需 Dart 侧，未装 Android SDK）**：
  - Flutter 3.47.1：**正确镜像 URL**（注意 BUILD.md v0.6.1 记录的路径有误，缺一层 `flutter/`）：
    `https://mirrors.cloud.tencent.com/flutter/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz`（约 1.5GB）
    备用：`https://storage.flutter-io.cn/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz`。
  - 解压到 `/opt/flutter` 后需 `git config --global --add safe.directory /opt/flutter`。
- **仅 Dart 侧流程**（数据库 schema 改动时必跑）：
  ```bash
  export PATH=/opt/flutter/bin:$PATH
  export PUB_HOSTED_URL=https://pub.flutter-io.cn
  export FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter
  cd /workspace && flutter pub get
  dart run build_runner build --delete-conflicting-outputs   # 生成 database.g.dart / daos/*.g.dart
  flutter analyze    # 0 error / 0 warning
  flutter test       # 全部通过
  ```
  - 注意：Flutter 3.47 下 `--delete-conflicting-outputs` 已被忽略（仅警告，不影响生成）。
- **功能**：答案库支持"卷次+题号"认领（schema v7：新增 `answer_papers` 表，`answer_library` 加 `paper_id`/`question_no`，无题干条目 question_text/hash 允许为空）；解题侧"拆题→答案库匹配→未命中才走 AI"。

### v0.7.4（✅ 已成功编译并发布，小版本更新：0.7.3 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.4+21`；`settings_screen.dart` 底部文案 `v0.7.4`。
- **本次功能/修复**：
  1. **应用图标圆角统一**：调研主流软件（微信/QQ/B站/网易云音乐/钉钉/Photoshop/DaVinci Resolve 等）图标圆角实践，确定 **20% 圆弧圆角**（Android 安全值区间、iOS squircle 兼容、主流 App 常见值）。用 PIL 脚本从母版 `assets/icon/app_icon.png` 批量生成：Android 各密度 legacy 图标（mipmap-*）、Windows 多尺寸 `app_icon.ico`（16/24/32/48/64/128/256px，手动构造 ICO 头，避免 PIL 多帧保存只落首帧的坑），四角透明处理。
  2. **数据同步修复**（`sync_service.dart`）：
     - 上传未拿到后端 id 时不再标记已同步（避免反馈/删除功能因本地 id 与后端不一致而失效）。
     - 下拉回写时同步 `action_type` 与 `user_feedback` 双写（`correct/wrong` 判定兼容旧字段），确保错题查询准确。
  3. **答案库命中记录**（`solve_provider.dart`）：插入时直接标记 `synced=true`，避免被误上传到后端。
  4. **异步 context 安全**（`knowledge_screen.dart`）：AI 调用（最长 180s）返回后先 `if (!mounted) return` 再使用 context，修复页面退出后崩溃。
  5. **AI 错误信息提取**（`ai_service.dart`）：兼容 `{error: string}` 与 `{message: string}` 两种错误响应形状，提升故障定位能力。
  6. **file_picker 升级至 10.3.10**（修复 compileSdk 36 构建失败）：
     - 根因：旧版 `file_picker 8.3.7` 写死 `compileSdk 34`，而 `flutter_plugin_android_lifecycle` 新版要求依赖方 compileSdk≥36，`checkReleaseAarMetadata` 校验失败。
     - 历史方案（sed 改 pub-cache 插件源码）本次不再需要：10.3.10 改为 `compileSdk flutter.compileSdkVersion`，跟随 Flutter 默认 36。
- **构建**：`flutter build apk --release -PsigningEnabled`，Gradle 阶段约 **397.4s**（依赖变更后全量重编）。产物 **app-release.apk 74.4MB**。
- **签名**：`feature/signing-config` 分支取 `upload-keystore.jks`+`key.properties`（不并入 main）；`apksigner verify --print-certs` → CN=STDeel，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`（与历史一致）。产物改名 `app-0.7.4.apk`。
- **发布**：先 `git push` 源码到 `main`（commit `3f6b003` 图标+bug 修复、`0fc9d9f` file_picker 升级），Windows 分支 Actions 构建安装器 `stdeel-setup-0.7.4.exe`；`gh release create v0.7.4 --prerelease` 并上传 `app-0.7.4.apk` + `stdeel-setup-0.7.4.exe`（0.7.4 < 1.0.0 → Pre-Release，双端同一 tag）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.4
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.7.4.apk`，保持 `main` 干净。

### v0.7.5（✅ 已成功编译并发布，小版本更新：0.7.4 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.5+22`；`settings_screen.dart` 底部文案 `v0.7.5`。
- **本次修复**：
  1. **[t0] 后台/锁屏时 AI 流被切断（unknown）**（`lib/services/solve_wakelock.dart` 新增 + `lib/services/failover_manager.dart` 集成）：
     - 根因：App 进后台/锁屏后 Android 进入 Doze / App Standby，网络被系统挂起，正在进行的 AI 流式连接被切断 → Dio 报 `unknown`。
     - 方案：引入 `wakelock_plus ^1.2.0`，实现引用计数唤醒锁 `SolveWakelock`；`FailoverManager._run` 解题全程 `acquire()`，`finally` 中 `release()`。引用计数支持嵌套（拆题→解题链路），仅当所有引用释放才真正 `disable()`。
  2. **[t0] 同模型自动重连**（`ai_service.dart` 重构 `_runStream`）：网络被系统挂起导致连接中断且尚未输出任何回答内容时，对可重试错误（connectionTimeout/sendTimeout/receiveTimeout/transformTimeout/connectionError/unknown）自动重连一次并重置 think 计时。
  3. **[unknown 日志细化]**（`ai_service.dart` `_dioErrorText` default 分支）：原日志仅记录 `unknown` 单字符串；现记录 DioException 类型、message、底层 error、response 状态码、请求 method+URL、堆栈前 6 行，写入 FaultLogService 供用户复制反馈定位。
- **构建**：`flutter build apk --release -PsigningEnabled`（环境重建后：Flutter SDK 3.35.x + Android SDK + 依赖拉取）。产物 **app-release.apk 74.4MB**。
- **签名**：`feature/signing-config` 分支取 `upload-keystore.jks`+`key.properties`（不并入 main），产物改名 `app-0.7.5.apk`。
- **发布**：`git push` 到 `main`（commit `524fa29`）；Windows 分支 merge main 后 Actions 构建安装器；`gh release create v0.7.5 --prerelease` 并上传 `app-0.7.5.apk`；Windows workflow 自本次起新增自动发布步骤（`gh release upload --clobber`），`stdeel-setup-0.7.5.exe` 由 Actions 直接上传到 v0.7.5。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.5
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.7.5.apk`，保持 `main` 干净。

### v0.7.5 re-build（✅ 修复全模型调用失败回归，覆盖发布）
- **场景**：v0.7.5 首次实测「所有模型均调用失败、与模型组合无关、错误日志无任何记录」。经 diff 审查 `524fa29`，定位回归根因：
  - **根因**：`ai_service.dart` 新增的 `late Timer thinkTimer;` 无初始化器。`_runStream` 首次调用 `resetThinkTimer()` 时，`thinkTimer?.cancel()` 读取未初始化的 late 变量 → **抛 `LateInitializationError`**，整个 `_runStream` 在发起 HTTP 请求前就崩溃（异步错误无 try/catch 覆盖，不落 FaultLogService），故所有模型「静默失败」且无任何故障日志。
  - **修复**：`late Timer thinkTimer` → `Timer? thinkTimer`，全部 `thinkTimer.cancel()` → `thinkTimer?.cancel()`（空安全），首次调用时短路为 null 不再抛错；重连后 `resetThinkTimer()` 正常重置。
- **验证**：`flutter analyze` → 0 error / 0 warning（仅历史 info 级 withOpacity 提示）。
- **构建**：环境重建（/opt 被清空）：Flutter SDK 用国内镜像极速拉取：
  `curl -sL -o /tmp/flutter.tar.xz https://storage.flutter-io.cn/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.4-stable.tar.xz`（约 1.5GB，20s 内完成；官方 storage.googleapis 极慢，勿用）；`tar xf` 到 `/opt/flutter`，`git config --global --add safe.directory /opt/flutter`。
  Android SDK：`sdkmanager --sdk_root=/opt/android --install "ndk;28.2.13676358"`（platforms;android-36 / build-tools;36.0.0 已存在）。`flutter build apk --release -PsigningEnabled` 首次 **573s 失败**（Gradle daemon 被 cgroup OOM 杀死，anon-rss 2.47GB 超限）。
- **⚠️ 构建 OOM 调优（本次新增，替代旧 -Xmx2048m）**：`android/gradle.properties` 的 `org.gradle.jvmargs` 改为
  `-Xmx1536m -XX:MaxMetaspaceSize=512m -XX:ReservedCodeCacheSize=96m -XX:+HeapDumpOnOutOfMemoryError -XX:-UseContainerSupport`
  （注意：Metaspace 低于 512m 会直接 `OutOfMemoryError: Metaspace`；堆 1536m + Metaspace 512m 组合实测不再触发 cgroup OOM）。构建前清理残留 `java`/Gradle/Kotlin 进程。重跑 Gradle 阶段 **44.8s**，产物 **app-release.apk 74.4MB**。
- **签名**：`feature/signing-config` 取 `upload-keystore.jks`+`key.properties`（不并入 main）；`apksigner verify --print-certs` → CN=STDeel，SHA-256 `ed7379e8...`（与历史一致）。产物改名 `app-0.7.5.apk`。
- **发布**：先 `git push` 源码到 `main`（commit `44e47a4` 修复 thinkTimer 回归），再 `gh release upload v0.7.5 app-0.7.5.apk --clobber` 覆盖损坏产物（版本号不变，0.7.5 < 1.0.0 → 仍为 Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.5
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/app-0.7.5.apk`，保持 `main` 干净。

### v0.7.6（✅ 已成功编译并发布，小版本更新：0.7.5 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.6+23`；`settings_screen.dart` 底部文案 `v0.7.6`。
- **本次修复**：
  1. **图片编辑裁切**（`lib/screens/image_edit_screen.dart` 重构）：裁切框由「固定原图比例」改为**自由比例**——四角/四边拖动缩放、框内整体移动；背景图片通过 `Transform` 固定（`_fitScale`/`_fitOffset`），不再随手势漂移；新增 1:1/3:4/4:3/16:9/9:16 比例锁定。
  2. **内建更新下载安装**（`lib/services/update_service.dart` + `android/.../MainActivity.kt` + `file_paths.xml`）：
     - APK 不再存临时目录：Android 10+ 经 `MediaStore.Downloads` 写入系统「下载」目录，Android 9- 写入公共 `Download/` 并经 FileProvider（`<external-path name="downloads" path="Download/"/>`）暴露给安装器；
     - 安装成功后删除缓存中的临时下载，避免废弃安装包积累膨胀；
     - UI 提示更新包保存路径（下载/xxx.apk），自动安装失败可手动兜底。
  3. **AGENTS.md** 新增「版本号强制递增」规则：每次更新必须至少递增小/中/大版本号（默认 c 位 +1），严禁不递增版本号发布。
- **构建**：环境被重置，`scripts/build-release.sh` 全自动自愈（Flutter 3.47.1 官方源直下约 2.5h；Android SDK cmdline-tools + 依赖全部缓存）。Gradle 阶段首次 **635s OOM**（cgroup 4G 杀死 daemon，首次并发下载依赖内存峰值超限），**依赖缓存后重试成功**。
- **脚本自愈修复（本次沉淀，`scripts/build-release.sh`）**：
  - `sdkmanager --list` 回退分支 `|| echo platforms;android-34` 未加引号被 shell 拆成命令 → 改为循环重试 + `${VAR:-platforms;android-34}` 兜底；
  - `flutter analyze` 只要存在任意 issue（含 info）就返回非零，`set -e` 直接终止 → 改为 `--no-fatal-infos` 落日志，仅 grep 到 `error/warning` 才终止；
  - Release tag / 产物名未剥离 `+<build>` 构建号（曾误生成 `v0.7.6+23`）→ `VERSION="${VERSION%%+*}"`；
  - 签名：本地无 `feature/signing-config` 分支时先 `git fetch origin` 再建本地 ref（仅本地，绝不合并 main）；签名文件缺失直接终止，防止产出 debug 签名 APK；
  - 启用 release 签名：`android/app/build.gradle.kts` 以 `project.hasProperty("signingEnabled")` 为准，脚本构建前向 `android/gradle.properties` 注入 `signingEnabled=true`，`trap` 保证构建后恢复。
- **签名**：`apksigner verify --print-certs` → `CN=STDeel`（与历史一致）。产物 **app-0.7.6.apk 74.3MB**。
- **发布**：`git push` 源码到 `main`（commit `6bbd7b2`）；`gh release create v0.7.6 --prerelease app-0.7.6.apk`（0.7.6 < 1.0.0 → Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.6
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.7.6.apk`，保持 `main` 干净。

### v0.7.6 重签覆盖发布（✅ 用户反馈安装提示「没有证书」）
- **用户反馈**：下载 v0.7.6 APK 两次安装均提示「没有证书」。
- **取证（环境再次被重置，无 apksigner）**：纯 Python 解析 APK Signing Block 提取 v2 签名者证书（openssl 比对）+ 重新下载 build-tools（`https://dl.google.com/android/repository/build-tools_r36_linux.zip`，注意是下划线 `_`，非 `-`）权威校验：
  - **原发布 v0.7.6 与 v0.7.5 的 APK 签名完全有效**：`apksigner verify` → `Verifies`，v2=true；证书 CN=STDeel、SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`、RSA 2048、有效期至 2056——与历史（v0.5.1 起）**完全一致**，未过期。
  - **问题点**：APK 仅 **v2 签名（v1=false、v3=false）**——AGP 9.1.0 产物为 v2-only。部分系统安装器/ROM 对仅 v2 签名包兼容性差（表现为「没有证书」类报错），且此前曾误发布过 debug 签名包，用户设备可能残留旧包冲突。
- **修复**：
  1. `feature/signing-config` 分支取回 `upload-keystore.jks`+`key.properties`（alias=stdeel），确认 keystore 证书指纹与历史一致；
  2. 用 `apksigner sign --ks ... --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true` 对已构建的 v0.7.6 重签 → **v1+v2+v3 全签名**，证书不变（jarsigner 验证 v1 有效、apksigner 验证 v2/v3 有效）；
  3. `gh release upload v0.7.6 --clobber` 覆盖发布，双端产物齐全（`app-0.7.6.apk` 74,368,007B + `stdeel-setup-0.7.6.exe`）；
  4. 管线防复发：`android/app/build.gradle.kts` 的 release signingConfig 显式 `enableV1Signing/enableV2Signing/enableV3Signing = true`，确保后续 `flutter build apk --release` 直接产出 v1+v2+v3 全签名包，无需再手工重签。
- **使用提示（给用户）**：若设备上曾安装过旧的（debug 签名）v0.7.6 包，需先卸载旧包再安装新包（签名不同无法覆盖升级）；若为正常升级（旧版为 STDeel 签名），可直接安装。
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`/tmp/*.apk`，保持 `main` 干净。

### v0.7.7（✅ 已成功编译并发布，小版本更新：0.7.6 → c 位 +1）
- **背景**：用户再次反馈「下载 v0.7.6 APK 两次安装均提示没有证书」，要求重新打包发布、确保有证书且签名与之前一致。
- **版本**：`pubspec.yaml version: 0.7.7+24`；`settings_screen.dart` 底部文案与更新卡片均 `v0.7.7`。
- **取证（关键结论）**：
  - 从 GitHub 重新下载已发布的 `app-0.7.6.apk`（74,368,007B）用 `apksigner verify --verbose` 验证：**v2/v3 均通过、证书 CN=STDeel、SHA-256 `ed7379e8...`，签名本身有效** → 排除「发布的包无证书」。
  - **根因定位为下载/转存过程文件截断损坏**：旧版本下载后只做「文件存在」检查，不校验大小/内容；文件传一半时安装器无法解析签名块 → 报「没有证书」。
- **本次修复（从根源解决，非重签补丁）**：
  1. `lib/services/update_service.dart` `downloadPackage`：新增 `expectedSize` 参数——下载完成后校验**实际大小 == GitHub 记录大小**，并检查 **APK 魔数**（ZIP 头 `PK\x03\x04`，空 ZIP `PK\x05\x06`），大小/魔数不符即抛「下载不完整」错误并重试，防止截断包流入安装器；
  2. `android/.../MainActivity.kt` `publishToDownloads`：MediaStore 转存（Android 10+）与 `copyTo` 直拷（Android 9-）后均**校验转存大小与源文件一致**，不一致即删除并抛「转存不完整」异常，防止转存截断；
  3. `lib/screens/settings_screen.dart`：调用 `downloadPackage` 时传入 `expectedSize: info.pkgSize`；
  4. `android/app/build.gradle.kts`：release signingConfig 显式 `enableV1Signing/enableV2Signing/enableV3Signing = true`（Gradle 产物直接带 v1 签名文件；apksigner 默认按 minSdk 24 跳过 v1 校验，用 `--min-sdk-version 21` 可验证 v1=true，jarsigner 亦通过）。
- **签名验证（v0.7.7 产物 app-0.7.7.apk 74,372,963B）**：
  - `apksigner verify --verbose --min-sdk-version 21` → **v1=true、v2=true、v3=true**，证书 CN=STDeel、SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`（与 v0.5.1 起所有历史版本一致）；SHA-1 `d2c1240651...`。
- **构建**：`flutter build apk --release -PsigningEnabled`（签名文件取自 `feature/signing-config`，仅本地构建用，不并入 main）。产物 **app-0.7.7.apk 74.4MB**。
- **发布（双端）**：`git push` 源码到 `main`（commit `864b830`）；`gh release create v0.7.7 --prerelease`（0.7.7 < 1.0.0 → Pre-Release）并上传 `app-0.7.7.apk`；`feature/windows-support` 分支用 `git checkout origin/main -- .` 同步共享代码（保留 `windows/` 专属文件，避免 unrelated-history 冲突）后 push，触发 build-windows Actions 构建 `stdeel-setup-0.7.7.exe` 并自动上传同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.7
- **给用户的安装提示**：请通过应用内「设置 → 检查更新」或本 Release 重新下载安装；若设备曾装过 debug 签名的旧包需先卸载。本版本下载链路已加双重完整性校验，可避免再次出现「没有证书」。
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`、`app-0.7.7.apk`，保持 `main` 干净。

### v0.7.8（✅ 已成功编译并发布，小版本更新：0.7.7 → c 位 +1，修复 HarmonyOS「没有证书」）
- **背景**：用户反馈 0.7.6/0.7.7 在荣耀 30（HarmonyOS 4.2.0.121）安装提示「没有证书」，而 0.7.4 及以前版本安装正常。**0.7.4 为绝对可用基准**（0.7.5 曾两次发布且其中一次含全模型调用失败回归，不作可靠参照）。
- **根因（重点比对新旧签名差异）**：
  - 对已发布资产逐一 `apksigner verify --verbose` 对比：**0.7.4 = v1(false)/v2(true)/v3(false) 仅 v2 签名**，可正常安装；**0.7.6 重签版与 0.7.7 = v1+v2+v3 全签名**，HarmonyOS 4.2 报「没有证书」。
  - 结论：HarmonyOS 4.2（荣耀 30）对 **v1+v2+v3 全签名 APK 兼容性差**；证书本身始终为 CN=STDeel、SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`（自 v0.5.1 起未变），**差异只在签名方案**。
- **修复**：`android/app/build.gradle.kts` release signingConfig 显式固定「仅 v2」：
  `enableV1Signing=false; enableV2Signing=true; enableV3Signing=false`（与 0.7.4 完全一致）；AGENTS.md 新增「APK 签名方案强制规则」，严禁再开启 v1/v3。
- **签名验证（0.7.8 产物 app-0.7.8.apk 74,302,208B）**：
  - `apksigner verify --verbose` → **v1=false、v2=true、v3=false**（与 0.7.4 逐项一致）；APK 内无 `META-INF/*.RSA`（v1）文件；
  - `apksigner verify --print-certs` → 证书 DN `CN=STDeel, OU=Dev, O=IFFCheckPass`，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`、SHA-1 `d2c1240651...`——与 0.7.4 基准包（下载自 GitHub Release）**完全一致**。
- **构建**：Flutter SDK 3.47.1 官方源直下极慢（约 20KB/s），改用国内镜像 `https://storage.flutter-io.cn/.../flutter_linux_3.47.1-stable.tar.xz`（约 10MB/s，2.5 分钟）；`pub get`/引擎产物同样走 `pub.flutter-io.cn`/`storage.flutter-io.cn` 镜像。Android SDK：cmdline-tools + platform-tools + platforms;android-36 + build-tools;36.0.0。
  - **⚠️ 构建 OOM 复发**：首次 Gradle 阶段 Gradle/Kotlin daemon 反复 `OutOfMemoryError: Metaspace` 卡死（`-XX:MaxMetaspaceSize=320m` 不足）。调优 `android/gradle.properties`：`-Xmx1280m -XX:MaxMetaspaceSize=512m`（cgroup 内存上限 4G 内可行），并清理残留 daemon 后重跑 Gradle 阶段 **374s** 成功，产物 **app-release.apk 74.3MB**。
- **发布（双端）**：`gh release create v0.7.8 --prerelease`（0.7.8 < 1.0.0 → Pre-Release）并上传 `app-0.7.8.apk`；`feature/windows-support` merge main 后 push 触发 build-windows Actions 构建 `stdeel-setup-0.7.8.exe` 并自动上传同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.8
### v0.7.9（✅ 已成功编译并发布，小版本更新：0.7.8 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.7.9+26`；`settings_screen.dart` 底部文案与更新卡片均 `v0.7.9`。
- **本次修复**：
  1. **[t0] 后台 / 切换其他软件时 AI 流式回答必断**（`android/.../SolveForegroundService.kt` 新增 + `MainActivity.kt` 注册通道 + `lib/services/solve_wakelock.dart` 整合）：
     - 根因：App 放入后台 / 打开其他软件后，Android（尤其荣耀/鸿蒙等国产 ROM）执行激进冻结（App Freeze / App Standby），进程被挂起 → 正在进行的 AI 流式连接被系统切断，恢复前台后需重新开始回答。
     - 方案（三层保障）：
       a. **前台服务** `SolveForegroundService`：解题期间 `startForeground` 运行（低重要性通知通道 `stdeel_solve`，不打扰），将进程提升为前台优先级，系统不再冻结进程或挂起网络；
       b. **PARTIAL_WAKE_LOCK**：服务持有 CPU 唤醒锁，屏幕熄灭/后台时 CPU 保持唤醒，网络不挂起；
       c. **流式恢复**（`lib/services/ai_service.dart` 新增 `_tryFinishPartial`）：流中断时若已解析到部分回答，则用已接收内容完成结果，不再整段丢失。
     - 生命周期：`SolveWakelock.acquire()/release()` 引用计数管理，首次 acquire 启动前台服务 + `WakelockPlus.enable()`，全部释放才 `stop` 服务 + `disable()`；stop 用 `stopService`（避免 Android 8+ 后台 `startService` 抛 IllegalStateException）。
     - AndroidManifest 新增 `WAKE_LOCK` / `FOREGROUND_SERVICE` 权限与服务声明（`foregroundServiceType="dataSync"`）。
  2. **图片裁切主图不撑满**（`lib/screens/image_edit_screen.dart` `_fitLayout`）：缩放由 `math.min`（contain，留黑边）改为 `math.max`（cover）并移除 0.98 缩放系数，主图宽度或高度至少一个方向撑满屏幕显示区域。
- **构建**：Flutter SDK 3.47.1（`/opt/flutter`）+ Android SDK（`/opt/android`，含 platform-34/35/36、build-tools 36.0.0）+ JDK17。`flutter build apk --release -PsigningEnabled`，Gradle 阶段约 **1202.7s**（首次含插件 Kotlin 重编 + 自动安装 platform-34/35）。产物 **app-release.apk 74.3MB**。
- **签名**：`feature/signing-config` 分支取 `upload-keystore.jks`+`key.properties`（不并入 main）；`apksigner verify --verbose` → **v1=false、v2=true、v3=false**（与 0.7.4/0.7.8 基准完全一致）；无 `META-INF/*.RSA`（v1）文件；`--print-certs` → `CN=STDeel, OU=Dev, O=IFFCheckPass`，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`。产物改名 `app-0.7.9.apk`。
- **发布（双端）**：`git push` 源码到 `main`（commit `0961aa1`）；`feature/windows-support` merge main（解决 pubspec.yaml/pubspec.lock/settings_screen.dart 版本号冲突，取 main 侧 0.7.9，commit `8f82916`）后 push 触发 build-windows Actions；`gh release create v0.7.9 --prerelease`（0.7.9 < 1.0.0 → Pre-Release）并上传 `app-0.7.9.apk`；`stdeel-setup-0.7.9.exe` 由 Actions 自动构建并上传同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.7.9
- **坑（本次新增）**：仓库为浅克隆（shallow）时 `feature/windows-support` 与 `main` 无共同祖先，`git merge` 报 `refusing to merge unrelated histories` → 先 `git fetch --unshallow origin` 拉全历史再 merge。
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 `main` 干净。

### v0.9.0（✅ 已成功编译并发布，中版本巨大更新：0.7.9 → b 位 +1）
- **版本**：`pubspec.yaml version: 0.9.0+27`；`settings_screen.dart` 底部与更新卡片均 `v0.9.0`。
- **本次升级（6 大项 + 1 紧急修复）**：
  1. **供应商化 AI 模型配置**（BREAKING）：`AiCombo` 扁平组合 → `AiProvider`/`AiModel` 层级（`lib/models/ai_provider.dart`）。每供应商含 Base URL/API Key/多模型；每模型自定义名、多模态开关、唯一编号（`供应商序号-模型序号`）；界面统一「用户模型名」`编号+供应商名+模型名`。`SettingsProvider` 重构：`buildSplitChain()/buildSolveChainPlain()/buildSolveChainMultimodal()`。旧 `AiCombo` JSON 加载时自动迁移为单模型供应商。
  2. **两阶段调用管线**：Stage A 拆图分割（多模态链按 `imageSplitPrompt` 提取题目标记 `needs_multimodal`）→ 答案库匹配（命中直出）→ Stage B 读题解答（未标记题优先非多模态省经费；标记题/回退多模态；多模态与非多模态来自不同供应商时并行 `_streamSolveGroup` + `_emitDone`）。拆图全失败回退整图 streaming。
  3. **组合配置 UI**：新 `provider_config_screen.dart`/`provider_edit_screen.dart`/`model_edit_screen.dart`/`model_order_screen.dart`（拆图分割仅多模态 / 读题解答两板块，拖动排序+点击启停）。删除旧 `combo_edit_screen.dart`。
  4. **设置页卡片化**：每类设置改为可折叠 `_ExpCard`（默认折叠，点击展开，缩屏）。
  5. **本地备份**：`backup_service.dart` 导出/导入 JSON（解题记录+知识点），`file_picker` 存取、幂等去重；`solve_record_dao` 增 `existsBySourceKey/insertFromBackup`，`knowledge_dao` 增 `importAbsolute`。
  6. **照片编辑底图全屏适配（紧急）**：`image_edit_screen.dart` 底图改为显式未旋转尺寸渲染（RotatedBox 奇数转交换宽高后显示恰为 `_rotatedSize`），cover 缩放 `_fitScale/_fitOffset` 与显示尺寸精确一致，保证底图始终撑满视口、旋转无黑边/偏差。
- **环境重建（/opt 全部被清空，自动自愈）**：Flutter 3.47.1 用 `storage.flutter-io.cn` 镜像（2.5 分钟）装到 `/opt/flutter`；Android SDK 从 `mirrors.cloud.tencent.com/AndroidSDK/` 直下 `platform-36_r02.zip`（→`platforms/android-36`）、`build-tools_r36_linux.zip`（→`build-tools/36.0.0`，内层为 `android-16/` 需摊平重命名）、`platform-tools_r37.0.1-linux.zip`、`android-ndk-r28c-linux.zip`（→`ndk/28.2.13676358`）；platform-35 dl.google 可直下、platform-34 腾讯/阿里镜像均无 base（404），改用 sdkmanager `JAVA_HOME=.../java/17.0.2` 安装后由 Gradle 自动补装。
- **⚠️ dl.google 不稳定 / 镜像缺包新坑**：
  - `sdkmanager --install` 在 JDK25 下静默退出 → 必须显式 `export JAVA_HOME=/root/.local/share/mise/installs/java/17.0.2`；
  - Gradle 挂等 platform-34/35 下载（dl.google 不可靠）→ 用腾讯镜像 zip 手动摊平到 `platforms/`，或将插件 compileSdk 全部抬到 36 以跳过 34：`sed -i -E 's/compileSdk(Version)? +3[0-4] */compileSdk\1 36/' .../wakelock_plus|package_info_plus|flutter_local_notifications/android/build.gradle`；
  - Flutter AOT 引擎 artifact 未缓存时 `flutter build` 卡在 `storage.googleapis.com` → 先 `export FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter` 再 `flutter precache --android`。
- **构建**：`flutter build apk --release -PsigningEnabled`，analyze 0 error、`flutter test` 全绿；Gradle 阶段约 **503.4s**。产物 **app-release.apk 74.6MB**，改名 `app-0.9.0.apk`。
- **签名**：`feature/signing-config` 取 jks/key.properties（不并入 main）；`apksigner verify --verbose` → **v1=false、v2=true、v3=false**；无 `META-INF/*.RSA`（v1）；`--print-certs` → `CN=STDeel, OU=Dev, O=IFFCheckPass`，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`。
- **发布（双端）**：`gh release create v0.9.0 --prerelease`（0.9.0 < 1.0.0 → Pre-Release）并上传 `app-0.9.0.apk`；`feature/windows-support` merge main 后 push 触发 build-windows Actions 构建 `stdeel-setup-0.9.0.exe` 并自动上传同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.0
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 `main` 干净。

### v0.9.1（✅ 已成功编译并发布，小版本修复：0.9.0 → c 位 +1，模型无法添加/保存后消失）
- **版本**：`pubspec.yaml version: 0.9.1+28`；`settings_screen.dart` 角标/更新卡片 `v0.9.1`。
- **bug（模型模块严重缺陷）与修复**：
  - **根因1·同引用清空**：`provider_edit_screen.dart` 的 `_addModel/_editModel` 末尾执行
    `widget.initial.models..clear()..addAll(updated.models)`；而编辑已有供应商时 `widget.initial`
    就是 `SettingsProvider._providers` 中**同一个对象引用**，`updated.models` 与该列表是**同一个 List**，
    clear 后 addAll(空) → 模型列表被清空 → 「添加的模型保存后就消失」。
  - **根因2·新建供应商找不到 provider**：`ModelEditScreen._save` 调 `saveModel(providerId,model)`，
    而新建供应商尚不在 `_providers` 中，`firstWhere(orElse: throws)` 抛 `StateError('供应商不存在')`
    → 「根本添加不了模型」。
  - **修复**：模型编辑改为**页间返回值协调**——`ModelEditScreen` 不再直接写 SettingsProvider，
    通过 `Navigator.pop(ModelEditOutcome{model,deleted})` 返回；`provider_edit_screen.dart` 用**本地列表**
    `_models` 维护（添加/编辑/删除先改本地），点「保存供应商」时把整个 provider（含全部模型）一次性
    `saveProvider`。同时给 `ModelEditScreen` 传入 `baseUrl/apiKey` 供「获取模型列表」使用（不依赖
    SettingsProvider）。从而同时消除「同引用清空」与「新供应商找不到」两类 bug。
- **构建**：增量 Gradle 阶段约 **157.6s**。产物 **app-release.apk 74.5MB**，改名 `app-0.9.1.apk`。
- **签名**：`apksigner verify --verbose` → **v1=false、v2=true、v3=false**；`--print-certs` → `CN=STDeel`，
  SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`（与基准一致）。
- **发布（双端）**：`gh release create v0.9.1 --prerelease`（0.9.1 < 1.0.0 → Pre-Release）并上传
  `app-0.9.1.apk`；`feature/windows-support` merge main 后 push 触发 build-windows Actions 构建
  `stdeel-setup-0.9.1.exe` 并自动上传同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.1
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 `main` 干净。

### v0.9.2（✅ 已成功编译并发布 —— 应 0.9.1 "没有证书" 反馈重出）
- **背景**：用户反馈 0.9.1 在荣耀30/HarmonyOS 安装仍报"没有证书"，与历史 v1+v2+v3 场景相似。
- **诊断（先于重建）**：
  - 对已发布 `app-0.9.1.apk` 做字节级签名块解析：`v1`（META-INF 签名文件）= 无、`v3`（0xf05368c0 块）= 无、
    签名块 id = `[0x7109871a(v2), 0x5ff0a200]`；并以 DER-X.509 提取 v2 证书 SHA-256 =
    `ED73:79:E8:34:86:70:43:22:DB:A4:33:61:DD:E1:6C:30:7F:E6:4F:8F:DA:BD:C7:E4:37:F7:0E:B4:57:F9:33`。
  - 与可用基准 `app-0.7.4.apk`、`app-0.7.9.apk` 三者**签名方案与证书完全一致** → 判定非签名配置回归，
    多为设备端覆盖安装残留缓存所致；按 AGENTS.md「版本号强制递增」重出 0.9.2（c 位 +1）。
- **工具链（本沙箱重建，因环境已重置）**：
  - Flutter **3.47.1**（stable revision `6655482ec0`）/ Dart **3.13.1**。
  - JDK 17（`mise` 安装于 `/root/.local/share/mise/installs/java/17.0.2`；`gradle.properties` 固定）。
  - Gradle **9.3.1**（wrapper 走腾讯镜像 `mirrors.cloud.tencent.com/gradle`，`android/settings.gradle.kts` 已用阿里云 Maven）。
  - Android SDK（全部从腾讯镜像 `mirrors.cloud.tencent.com/AndroidSDK` 直下 zip 解压）：
    - `platform-tools_r37.0.1-linux.zip` → `platform-tools/`
    - `platform-36_r02.zip` → `platforms/android-36/`
    - `build-tools_r36_linux.zip`（解压顶层目录名是 `android-16`，内容即 build-tools）→ `build-tools/36.0.0/`
    - `android-ndk-r28c-linux.zip` → `ndk/28.2.13676358/`
    - `commandlinetools-linux-*.zip` → `cmdline-tools/latest/`
    - `platforms;android-34` 用 `sdkmanager --install` 补齐（`flutter_local_notifications`、
      `package_info_plus`、`wakelock_plus` 三插件硬编码 `compileSdk 34`）；`android-35`、`CMake 3.22.1` 由 Gradle 自动装。
  - 许可文件（手写，需含官方哈希）：
    - `licenses/android-sdk-license`：`8933bad161af4178b1185d1a37fbf41ea5269c55` + `24333f8a63b6825ea9c5514f83c2829b004d1fee`
    - `licenses/android-sdk-preview-license`：`84831b9409646a918e30573bab4c9c91346d8abd`
- **关键坑**：Gradle 自动装缺失 platform 前会校验 license；license 哈希不全会报 `Failed to install ... licenses not accepted`。
  修好 license 哈希并装 `platforms;android-34` 后构建通过。
- **构建**：签名文件取自 `feature/signing-config`，临时注入 `signingEnabled=true`；`pub get → build_runner →
  analyze（121 issues 全 info，无 error/warning）→ build apk --release`。Gradle 阶段（增量）约 **508.9s**。
  产物 **app-release.apk 74.5MB**，改名 `app-0.9.2.apk`。
- **签名校验**：`apksigner verify --verbose` → **v1=false、v2=true、v3=false、v3.1=false、v4=false**、Signers=1；
  `--print-certs` → `CN=STDeel, OU=Dev, O=IFFCheckPass`，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`
  （与基准 0.7.4/AGENTS.md 完全一致）。
- **发布**：`gh release create v0.9.2 --prerelease`（0.9.2 < 1.0.0 → Pre-Release）上传 `app-0.9.2.apk`。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.2
- **双端补齐（本次修正，不再依赖用户侧）**：拉取 `origin/feature/windows-support`（该分支留有
  `.github/workflows/build-windows.yml`、`docs/BUILD-win.md`、`scripts/windows_installer.iss`、`windows/` 平台工程）。
  用 `git checkout origin/main -- .` 覆盖共享文件（保留 windows 专属文件与 workflow），提交推回该分支
  （commit `eb781a5`），自动触发 `build-windows` Actions（run `36704917225`，5m52s）→ Inno Setup 打包
  `stdeel-setup-0.9.2.exe` 并 `gh release upload --clobber` 自动上传，v0.9.2 双端齐全
  （`app-0.9.2.apk` + `stdeel-setup-0.9.2.exe`）。
  - 教训：v0.9.2 初次发布时误判无 Windows CI，把双端补发推给用户；实际 Windows 生产链一直在
    `feature/windows-support` 分支，每次发布必须按此流程补双端。
- 收尾：恢复 `android/gradle.properties`、删除 `android/upload-keystore.jks`、`android/key.properties`，`main` 干净。

### v0.9.3（✅ 双端构建并发布：本地备份新增 AI 供应商配置）
- **版本**：`pubspec.yaml version: 0.9.3+30`（小版本 +1）。功能：本地备份（导出/导入）新增 AI 供应商配置
  （`backup_service.dart` 备份结构升到 version 2，新增 `ai_providers` 字段，含供应商名 / Base URL / **API Key** /
  模型与两阶段顺序启用；兼容旧 version 1 备份）。`settings_provider.dart` 新增 `replaceAllProviders` 批量写回，
  `settings_screen.dart` 导出传入当前 providers、导入恢复并提示「AI 配置 N 组」。
- **工具链**：本沙箱 Flutter 3.47.1 于 `/opt/flutter`，Android SDK 于 `/opt/android`。
  因沙箱重建，重新下载：Flutter SDK 走腾讯镜像 `mirrors.cloud.tencent.com/flutter`（1.5G）；Android 组件走
  `mirrors.cloud.tencent.com/AndroidSDK/`：`platform-36_r02.zip`、`build-tools_r36_linux.zip`、
  `platform-tools_r37.0.1-linux.zip`、`android-ndk-r28b-linux.zip`（NDK=28.2.13676358），解压到
  `platforms/android-36`、`build-tools/36.0.0`、`platform-tools`、`ndk/28.2.13676358`；建 `licenses/` 接受许可。
  Gradle 9.3.1-all（腾讯镜像 wrapper）运行于 JDK 17.0.2、wrapper 用 JDK 25；`local.properties` 写作
  `sdk.dir=/opt/android` + `flutter.sdk=/opt/flutter`。构建期间 Gradle 自动补装 Platform 34/35 与 CMake 3.22.1。
- **构建**：`flutter build apk --release`（首次含依赖下载，1547.9s）→ `app-release.apk 74.6MB`。
- **签名校验**：`apksigner verify --verbose` → **v1=false、v2=true、v3=false、v3.1=false、v4=false**、Signers=1；
  `--print-certs` → `CN=STDeel`，SHA-256 `ed7379e83486704322dba43361dde16c307fe64f8fdabdc7e437f70eb457f933`
  （与基准完全一致）。
- **发布（双端）**：`gh release create v0.9.3 --prerelease`（0.9.3 < 1.0.0 → Pre-Release）上传 `app-0.9.3.apk`；
  首次 create 上传报 HTTP 500 但生成了 Draft，改用 `gh release upload … --clobber` + `gh release edit --draft=false --prerelease`
  成功发布。Windows：`feature/windows-support` `git checkout origin/main -- .` 同步共享代码（commit `069cbca`）→ push 触发
  `build-windows`；首次 run（36707620142）在「发布安装器」步骤失败——因 v0.9.3 Release 尚未创建、`gh release upload`
  找不到 tag；等 Release 就绪后给 `.github/workflows/build-windows.yml` 加注释 push（`a9e5050`）触发重建
  `stdeel-setup-0.9.3.exe` 并 `--clobber` 上传成功。v0.9.3 双端齐全。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.3
- 收尾：恢复 `android/gradle.properties`、删除签名文件、回退 `pubspec.lock`（镜像 URL 元数据差异）、删根目录 APK，`main` 干净。

### v0.9.4（✅ 双端构建并发布：修复「模型调用顺序拖动失效」）
- **版本**：`pubspec.yaml version: 0.9.4+31`（小版本 +1）。修复：`settings_provider.dart` 的
  `reorderStage` 此前只对**副本列表**做 `models[i].copyWith(order:i)`，从未写回 `_providers`，
  导致拖动后 UI 刷新即复原。现重写为「跨所有供应商构建与 UI 完全一致的全局列表 → 移动 →
  写回全局唯一 order（0..n-1）」，并消除 widget 层与 provider 层重复 `-1` 造成的索引错位，
  过滤条件（split 仅多模态 / solve 仅 solveEnabled）与 UI `_collectForSplit/_collectForSolve` 保持一致。
- **工具链**：沙箱重建后按 v0.9.3 流程重新下载：Flutter 3.47.1（腾讯镜像 1.5G）、
  Android SDK 组件（腾讯镜像）：`platform-36_r02.zip`、`build-tools_r36_linux.zip`、
  `platform-tools_r37.0.1-linux.zip`、`android-ndk-r28b-linux.zip`（NDK=28.2.13676358）；
  JDK 17.0.2（mise）由 gradle.properties 固定，`android/local.properties` 写 `sdk.dir=/opt/android` + `flutter.sdk=/opt/flutter`。
- **构建**：build_runner → analyze（121 个 info，无 error/warning）→ 注入 `signingEnabled=true` 后
  `flutter build apk --release`（1103.6s）→ 恢复 gradle.properties → `app-release.apk 74.6MB`。
- **签名校验**：`apksigner verify --verbose` → **v1=false、v2=true、v3=false、v3.1=false、v4=false**、Signers=1；
  `--print-certs` → `CN=STDeel`，SHA-256 `ed7379e8...f933`（与基准一致）。
- **发布（双端）**：`gh release create v0.9.4 --prerelease` 上传 `app-0.9.4.apk`
  （0.9.4 < 1.0.0 → Pre-Release）。随后将 `main` 合并同步到 `feature/windows-support` 并 push
  触发 `build-windows` 构建 `stdeel-setup-0.9.4.exe` 上传到 v0.9.4。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.4
### v0.9.5（✅ 已成功编译并发布，小版本修复：0.9.4 → c 位 +1，相册选择界面回归 + 模型级连通性测试）
- **版本**：`pubspec.yaml version: 0.9.5+32`；`settings_screen.dart` 角标/更新卡片 `v0.9.5`。
- **bug（手机端「从相册选择」打开的是文件选择器）与修复**：
  - **根因**：`pubspec.yaml` 的 `image_picker: ^1.0.7` 是宽约束，环境重建后 `pub get` 把传递依赖
    `image_picker_android` 解析到 **0.8.13+23**；该版本起在无 Android Photo Picker 的设备
    （荣耀/HarmonyOS 这类）`ImageSource.gallery` 回退为 `ACTION_GET_CONTENT` → 打开「文件选择器」
    而非旧版 `ACTION_PICK` 的「系统相册」。行为随依赖版本漂移，与代码无关。
  - **修复（不再依赖 image_picker 内部实现）**：
    a. `MainActivity.kt` 新增 `stdeel/gallery` 通道 `pick` 方法：`Intent.ACTION_PICK` +
       `MediaStore.Images.Media.EXTERNAL_CONTENT_URI` 恒定拉起系统「相册」选择界面；
       `onActivityResult` 中把临时授权的 content:// URI 立即拷贝到 cacheDir
       （按 MIME 定扩展名 jpg/png/webp/gif/heic），返回绝对路径；取消返回 null。
    b. `home_screen.dart` `_pickImage`：Android 相册优先走原生通道（取消静默结束），
       `PlatformException/MissingPluginException` 时回退 image_picker；相机与 Windows 桌面路径不变。
- **新增功能（模型级连通性测试）**：`model_edit_screen.dart` 增加「测试连通性」按钮 + 结果卡片，
  用当前输入的 Model ID（允许未保存）+ 供应商 baseUrl/apiKey 即时验证单个模型可达性；
  原有供应商页整体测试保留。
- **环境重建（/opt 再次被重置，自动自愈）**：同 v0.9.0 流程——Flutter 3.47.1（flutter-io.cn）+
  腾讯镜像直下 platform-36/build-tools 36.0.0/platform-tools r37/NDK r28c（文件名见 v0.9.0 段）；
  build-tools 内层目录为 `android-16` 需摊平重命名为 `36.0.0`；插件 compileSdk 34→36 补丁照旧。
- **构建**：analyze 0 error/warning；Gradle 阶段约 **950s**（全新环境首次编译）。产物 **74.6MB**，
  改名 `app-0.9.5.apk`。
- **签名校验**：v1=false、v2=true、v3=false、v3.1=false；`CN=STDeel`，SHA-256 `ed7379e8...f933`（与基准一致）。
- **发布（双端）**：`gh release create v0.9.5 --prerelease` 上传 `app-0.9.5.apk`
  （0.9.5 < 1.0.0 → Pre-Release）；`main` 合并到 `feature/windows-support` push 触发
  `build-windows` 构建 `stdeel-setup-0.9.5.exe` 上传到 v0.9.5。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.5
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 `main` 干净。

### v0.9.6（✅ 双端构建并发布，小版本修复：0.9.5 → c 位 +1）
- **版本**：`pubspec.yaml version: 0.9.6+33`；`settings_screen.dart` 角标/更新卡片 `v0.9.6`。
- **本次变更（移除拆题逻辑 + 图片编辑页修复）**：
  1. **移除「拆图分割」两阶段管线，改回多模态直答**：0.9.0-0.9.5 的
     「Stage A 拆图分割 → 答案库匹配 → Stage B 分组解答」实测拆题成功率极低、
     失败后不能自动回退且徒增耗时，整体移除。`solve()` 恢复为整图（base64）
     直接交调用链按序流式解答（`_solveImage`，Failover 语义保留）；删除
     `_trySplitImage`/`_matchFromLibrary`/`_solveStageB`/并行 `_streamSolveGroup`/
     卷次弹窗（`resumeWithPaper`/`cancelPaperChoice`/`hasPaperChoice`）等全套机制。
  2. **模型配置只保留多模态语义**：`SettingsProvider.buildModelChain()` 收敛为
     单链（全部启用且完整的模型按 solveOrder 全局排序，不再按多模态/拆图分组）；
     `reorderStage/toggleStage` 简化为 `reorderModels/toggleModelEnabled`；
     「模型调用顺序」页改为单板块（停用模型仍显示可重新开启）；模型编辑页移除
     多模态开关与两阶段启用卡片（保存时统一 `multimodal: true`）；默认预置换成
     通义千问 VL / NVIDIA NIM / 智谱 GLM-4V（全部多模态）；删除
     `AiConfig.imageSplitPrompt`/`questionExtractPrompt`。
  3. **图片编辑页「图片缩在左上角」修复**：根因是 `StackFit.expand` 的紧约束
     把 `Image` 强制为视口尺寸，外层 `Transform` 再乘以 <1 的 cover 缩放 →
     双重缩小。修复：弃用 `RotatedBox`，把旋转（q×90° 顺时针，含 pre 平移）
     合成进 `_viewMatrix = T(offset)·S(scale)·T(pre)·R(angle)`；`Image` 外包
     `OverflowBox` 脱离紧约束按原始像素渲染，`Transform` 一次完成缩放+平移+旋转，
     cover 铺满逻辑在任意旋转角下精确成立。`_confirm()` 的视口→旋转图坐标映射
     与 isolate 旋转后裁切逻辑不变。
- **构建**：`flutter build apk --release -PsigningEnabled`；analyze 0 error/warning、
  `flutter test` 全绿。Gradle 阶段约 991.1s。产物 app-release.apk 74.4MB，改名
  `app-0.9.6.apk`。
- **签名**：`feature/signing-config` 取 jks/key.properties（不并入 main）；
  `apksigner verify` 仅 v2（v1/v3=false）；`--print-certs` CN=STDeel。
- **发布（双端）**：`gh release create v0.9.6 --prerelease`（0.9.6 < 1.0.0 →
  Pre-Release）上传 `app-0.9.6.apk`；`feature/windows-support` merge main 后 push
  触发 build-windows Actions 构建 `stdeel-setup-0.9.6.exe` 上传同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.6
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.7（✅ 双端构建并发布，小版本修复：0.9.6 → c 位 +1，"所有 AI 都报无法读到图片"）
- **版本**：`pubspec.yaml version: 0.9.7+34`；`settings_screen.dart` 角标/更新卡片 `v0.9.7`。
- **全链路排查（根因）**：
  - "无法读到图片"**不是应用内文案**（全仓 grep 无此串），而是**纯文本模型自己的回答**被当作解题结果展示。
  - v0.9.6 把解题改为整图直答、`buildModelChain()` 仅按 `solveOrder` 全局排序、**不再保证多模态优先**
    （迁移的旧组合 solveOrder 全为 0 时按供应商名排序，DeepSeek 等纯文本模型会排到链首）。
    整图请求先打到纯文本模型 → 它读不到 `image_url` 内容 → 按系统提示词把"无法读到图片"包成
    `{"questions":[...]}` 返回 → Failover 收到 `AiDone`（questions 非空）当作**成功**展示，不再切换模型。
- **修复（复用 v0.8 稳定行为 + 双层防护）**：
  1. `settings_provider.buildModelChain()`：全局排序后做 **v0.8 式稳定分区——多模态在前、非多模态在后**
     （Dart sort 非稳定，改用 where 分区保持组内全局序）。带图请求永远先由多模态模型读取。
  2. `failover_manager._run` **硬防护**：`base64Image` 非空时过滤掉非 multimodal 模型（记录跳过日志），
     纯文本模型不再收到图片请求；若过滤后链为空 → `AiFailed` 明确提示"当前启用的模型均不支持图片识别，
     请到设置勾选支持多模态"，不再产生"无法读到图片"的假成功结果。
  3. 文档拆分路径 `document_split_service` 自带多模态稳定排序，无需改动；`retry` 为纯文本不受影响。
- **构建环境自愈（沙箱 /opt 再次被重置）**：Flutter 3.47.1（腾讯镜像）→ /opt/flutter；
  Android SDK 腾讯镜像直下 platform-36/35 + build-tools r36 + platform-tools + NDK r28c；
  cmdline-tools + `JAVA_HOME=…/java/17.0.2` sdkmanager 补 platform-34；`flutter precache --android` 预取引擎。
- **验证**：`flutter analyze` 0 error/0 warning、`flutter test` 全绿。
- **发布（双端）**：`gh release create v0.9.7 --prerelease`（< 1.0.0 → Pre-Release）上传 `app-0.9.7.apk`；
  `feature/windows-support` merge main 后 push 触发 build-windows Actions 构建 `stdeel-setup-0.9.7.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.7
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.8（✅ 双端构建并发布，小版本修复：0.9.7 → c 位 +1，T0 数据完整性专项）
- **版本**：`pubspec.yaml version: 0.9.8+35`；`settings_screen.dart` 角标 `v0.9.8`。
- **用户实况（T0 级）**：0.9.7 覆盖安装后模型配置/账号绑定丢失；历史记录仍在；导入报错但实际导入成功；
  大退重进后 API 信息全没。
- **全链路排查结论**：
  - 数据库（schema v7）、prefs key、applicationId、数据库文件名全程未变——SQLite（历史记录）
    持久化正常印证了这一点；
  - "导入报错但实际导入成功"：旧导入逻辑 solve/knowledge 逐条**先写入**、AI 配置恢复在中途抛错时
    被外层笼统 catch 成"导入失败"，且 AI 配置从未写入 → **记录看似"丢了"（云端 user_id 未重绑 +
    模型配置未恢复）**，而大退后 UI 上自然全空；
  - 模型配置被覆盖的高危路径：`SettingsProvider.load()` 对无法识别的 JSON 静默 `defaultAiProviders()`，
    任何后续保存都会把默认模板持久化覆盖。
- **修复（对应 AGENTS.md 新增「数据完整性强制规则（T0 级）」）**：
  1. **启动强制核查**（新 `data_integrity_service.dart`，挂 `SettingsProvider.load()` 尾部，每次启动必跑）：
     快照关键 prefs（模型配置/username/device_id/user_id → `integrity_snapshot_json`，旧快照转 prev）
     → SQLite 各表可读+行数、模型配置可解析非空、账号一致性核查 → 自愈（username 有但 user_id 缺失时
     自动按 username 重绑云端账号，找回云端记录归属）→ 结果写 FaultLog 并在设置页「存储与缓存」可见。
  2. **模型配置防覆盖**：`load()` 对无法识别 JSON 先 salvage（任意结构抠取 provider/combo），
     失败留底 `ai_combos_json_corrupt` 再内存降级（绝不覆盖原值）；`_persist()` 覆盖写之前自动留底
     `ai_combos_json_prev`。
  3. **备份 v3 + 导入重构**（`backup_service.dart`）：
     - v3 备份新增 `username`（账号绑定）；导出带 providers（含 API Key）+ username；
     - 导入 **AI 配置恢复最优先**（先于任何记录写入）、**逐条容错**（单条失败进 warnings 明细，
       绝不笼统报"导入失败"）、**宽容格式**（v1/v2/v3、缺 type 但含已知字段、顶层裸 providers 数组、
       BOM、不强制 .json 扩展名均可）；
     - 导入后 `setUsername`（内部按 username 重绑 user_id）恢复云端记录归属；
     - UI：导入结果精确分类展示（记录/知识点/AI 配置组数/账号），警告明细弹窗列出。
  4. **AGENTS.md** 固化「数据完整性强制规则（T0 级，不可协商）」：持久化结构即契约、禁 drop 表、
     禁静默重置、覆盖前必留底、启动强制核查、备份必含模型配置与账号、发版前覆盖安装自测。
- **验证**：`flutter analyze` 0 error/0 warning、`flutter test` 全绿。
- **发布（双端）**：`gh release create v0.9.8 --prerelease` 上传 `app-0.9.8.apk`；
  `feature/windows-support` merge main 后 push 触发 build-windows Actions 构建 `stdeel-setup-0.9.8.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.8
- **数据恢复指引**：在 Windows 电脑上用 0.9.0+ 导出过备份的用户，升级 0.9.8 后在
  「设置 → 存储与缓存 → 导入恢复」选择备份文件即可一次性恢复：AI 模型 API 配置、账号绑定（自动重绑
  云端账号、找回云端记录）、解题记录、知识点。旧版（v1）备份仅含记录与知识点，AI 配置需手动重填。
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.9（✅ 双端构建并发布，小版本修复：0.9.8 → c 位 +1，"无法保存供应商" + 关键设置迁 SQLite）
- **版本**：`pubspec.yaml version: 0.9.9+36`；`settings_screen.dart` 角标 `v0.9.9`。
- **用户实况**：0.9.8 无法保存供应商；此前已反馈"大退后 API 信息全没、导入报错但实际成功"。
- **根因（与 T0 数据丢失同源，本次彻底定位）**：
  1. **SharedPreferences 官方文档明确声明"不保证写入落盘、must not be used for storing
     critical data"**，而此前模型配置/账号绑定/后端设置全部存放在 prefs；
  2. 用户截图 `java.lang.NoSuchMethodError: ...SharedPreferencesApi$Registrar.getAll(...)`
     证明该插件在真机 release 包中**整体调用失败** → prefs 读写全废：
     保存＝没写进去（表现为"无法保存供应商"），大退后读不到（表现为"配置全丢"）；
  3. 历史记录在 SQLite 中，故始终完好 —— 与"记录还在、API 信息没了"现象完全吻合。
- **修复（关键设置迁 SQLite，数据完整性根治）**：
  - 新增 drift `app_settings` 键值表（`lib/data/tables.dart`，schemaVersion 7→8，
    `onUpgrade` 仅 `create` 不重建）；新增 `AppSettingsDao`；
  - 新增 `lib/services/key_value_store.dart`：**写入用事务 + 回读校验**，校验不符即抛错，
    从根上杜绝"看似保存成功、大退后丢失"；
  - `BackendApi`、`FaultLogService` 全部改走 `KeyValueStore`（不再依赖 prefs）；
  - **一次性迁移**：首次启动若 `app_settings` 为空而旧 prefs 有数据，自动搬运全部已知 key
    （模型配置/账号/后端 URL/主题/超时/故障日志/完整性快照），老版本用户数据不丢；
  - `main()` 在 `runApp` 前 `KeyValueStore.ensureReady()`，保证任何读取前已就绪；
  - `provider_edit_screen` 保存增加 try/catch + 明确失败提示 + 空模型提醒。
- **AGENTS.md 更新**：新增强制条款——关键数据一律使用 SQLite（`KeyValueStore`），
  **严禁使用 SharedPreferences**（仅允许一次性迁移读取）；写入失败必须抛出并让 UI 提示。
- **⚠️ 构建踩坑（本次）**：编辑 `tables.dart` 时误删 `PendingDeletes` 表 →
  drift 生成器整体降级为空壳（`database.g.dart` 仅 30 行、`allSchemaEntities => []`）→
  analyze 报数百条 undefined。**判据：`database.g.dart` 行数骤减 / `allSchemaEntities => []`
  即表示生成失败**；补回表定义后重跑 build_runner 恢复（3653 行）。
- **验证**：`flutter analyze` 0 error/0 warning、`flutter test` 全绿。
- **新增交付**：`docs/REQUIREMENTS-CHECKLIST.md`（全量需求清单 + 逐条实现核对，含两条待裁决冲突项）。
- **发布（双端）**：`gh release create v0.9.9 --prerelease` 上传 `app-0.9.9.apk`；
  `feature/windows-support` merge main 后 push 触发 build-windows Actions 构建 `stdeel-setup-0.9.9.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.9
- **数据兼容性结论**：老用户（≤0.9.8）覆盖安装 0.9.9 后，关键设置由启动时自动从 prefs 迁移
  至 SQLite，模型配置/账号绑定**不再丢失**；drift v7→v8 仅新增空表，历史记录/知识点/答案库不受影响。
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.10（✅ 双端构建并发布，小版本：0.9.9 → c 位 +1，Markdown/LaTeX 渲染 + 部分错误）
- **版本**：`pubspec.yaml version: 0.9.10+37`；`settings_screen.dart` 角标 `v0.9.10`。
- **用户反馈**：AI 输出 `\frac{3}{4}`、`\sqrt{5}` 等 LaTeX 时软件不解析，答案显示为原始代码，难以阅读。
- **根因**：`LatexRenderer` 仅用 `SelectableText` 纯文本渲染，从未解析 LaTeX/Markdown。
  历史上曾用 flutter_tex（WebView）渲染，但在受限布局中常白屏，故退化为纯文本。
- **修复（新增 `lib/widgets/markdown_latex.dart`，纯 Dart 渲染，无崩溃风险）**：
  - 行内/块级 Markdown：标题、有序/无序列表、引用、代码块、分隔线、粗体/斜体/行内代码/删除线/链接；
  - LaTeX 识别：`$...$`、`$$...$$`、`\(...\)`、`\[...\]`，以及**裸命令**（AI 常不加 `$`）；
  - LaTeX → Unicode：`\frac{a+b}{2}` → `(a+b)/2`、`\sqrt{5}` → `√(5)`、`x^{2}` → `x²`、
    `\le`→`≤`、`\times`→`×`、希腊字母/箭头/集合符号等完整映射；未知命令安全降级为可读文本；
  - `LatexRenderer` 改为委托该组件，解题页/历史页/知识点页答案区全部自动生效；
  - 新增单元测试 8 条（分数/根号/上下标/运算符/定界符/普通文本不误伤），`flutter test` 全绿。
- **新增「部分错误」反馈（橙色 `#FF9F43`）**：
  - `AnswerCard` 左侧新增第 5 个按钮「部分错误」，`SolveProvider.markPartial()` 写入
    `userFeedback/actionType = partial`，知识点按「半掌握」累计（correct +1、wrong +1）；
  - 历史页新增「部分」按钮与橙色状态标记；错题复习查询包含 `wrong + partial`
    （`SolveRecordDao.getByFeedbackAny`）；云同步回写兼容 partial。
- **AI 拆分小题**：`AiConfig.systemPrompt` 明确要求——大题含多个小题（(1)(2)(3)/①②③）时，
  必须拆成 `questions` 数组中的独立条目，每个小题单独给出 content/answer/solution/knowledge_points；
  并要求数学公式使用标准 LaTeX（`\frac`、`\sqrt`、`x^{2}`）。便于逐小题标记正确/部分错误/错误。
- **本次构建踩坑（环境）**：
  - `flutter pub get` 长时间停在 `Downloading packages...`（本机构建网络访问 pub.dev 无响应）；
    解决：`scripts/build-release.sh` 默认改为 `PUB_HOSTED_URL=https://pub.flutter-io.cn`、
    `FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter`（CI 可用同名变量覆盖回官方源）。
    提交前把 `pubspec.lock` 中镜像 URL 还原为 `https://pub.dev`（内容哈希一致）。
  - Maven Central 429：`~/.gradle/init.gradle` 追加 `settings.dependencyResolutionManagement.repositories`
    镜像（仅追加、不清空），修复 includeBuild `flutter_tools/gradle`（`FAIL_ON_PROJECT_REPOS`）
    解析 `kotlin-stdlib` 时的 429。
  - 沙箱 `/opt` 会被不定期重置 → Flutter/Android SDK 丢失、构建"卡住"或报 `command not found`。
    解决：工具链改放**仓库内持久目录** `/workspace/.toolchain/{flutter,android}`（已加入 `.gitignore`，
    不随代码提交），`scripts/build-release.sh` 优先探测该目录，缺失时自动安装到该目录；
    此后覆盖安装 / 重建均无需重新下载 SDK。
- **验证**：`flutter analyze` 0 error/0 warning、`flutter test` 全绿。
- **发布（双端）**：`gh release create v0.9.10 --prerelease`（<1.0.0 → Pre-Release）上传 `app-0.9.10.apk`；
  `feature/windows-support` merge main 后 push 触发 build-windows Actions 构建 `stdeel-setup-0.9.10.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.10
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.11（✅ 双端构建并发布，小版本：0.9.10 → c 位 +1，修复「同步后题目状态被清空」）
- **版本**：`pubspec.yaml version: 0.9.11+38`；`settings_screen.dart` 角标 `v0.9.11`。
- **用户反馈**：题目状态（正确/错误/部分错误/疑问/重答）在本地正常，同步到服务端后被清空；
  且批量上传接口未携带状态字段。
- **根因**：
  1. `SyncService.pullSolveRecords()` 回写时**无条件**用后端字段覆盖本地
     `user_feedback` / `action_type`；后端未实现或未回传这两字段时，默认值
     `none` / `solve` 把本地已标记的状态清掉（"同步一次就丢"）。
  2. `uploadSolveResult()` 的批量 `questions[]` 里没有 `action_type` / `user_feedback`，
     后端无从落库状态（只有后续 PATCH 和单条补传才带）。
- **修复**：
  - 批量上传 `questions[]` 逐题附带 `action_type` + `user_feedback`（取自刚落库的本地记录）；
  - 下拉合并策略（`pullSolveRecords`）：后端**未回传明确反馈**（缺失/空串/`none`）时
    **不覆盖**本地已有的 `correct/partial/wrong`；本地存在**未同步的新状态**时以本地为准；
    只有后端明确回传反馈且本地无待传状态才以后端为准；
  - `SolveRecordDao.getByRemoteId()` 新增，用于按后端主键比对本地状态。
- **契约文档**：`docs/backend_api_spec.md` 明确要求后端在 `POST /solve-records`、
  `PATCH .../feedback`、`GET /solve-records` 四处**必须持久化并回传** `action_type` / `user_feedback`。
- **环境踩坑（本轮沙箱重置后重建工具链）**：
  - `/workspace/.toolchain` 亦被清空（虽在仓库目录内但被整体重置）→ 重新下载 Flutter 3.47.1（1.57GB）
    与 cmdline-tools；`sdkmanager` 安装 platform-36 时出现 `Unexpected end of ZLIB input stream`
    （下载损坏，platform-36 仅 12K、缺 `android.jar`），Gradle 卡在 `Preparing Install Android SDK Platform 36`。
    解决：从 Tencent 镜像 `https://mirrors.cloud.tencent.com/AndroidSDK/platform-36_r02.zip`
    重新下载解压到 `platforms/android-36`（校验 `android.jar` 存在、`Pkg.Revision=2`），再重跑构建。
  - Gradle 阶段 642.4s（缓存已热）；产物 75.7MB，签名校验仅 v2 / `CN=STDeel` 通过。
- **验证**：`flutter analyze` 无 error/warning（133 info）、`flutter test` 8 项全通过。
- **发布（双端）**：`v0.9.11` Pre-Release 上传 `app-0.9.11.apk`；同步 `feature/windows-support`
  触发 Actions 构建 `stdeel-setup-0.9.11.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.11
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.12（✅ 双端构建并发布，小版本：0.9.11 → c 位 +1，统一 Markdown/LaTeX 输出与全页面解析）
- **版本**：`pubspec.yaml version: 0.9.12+39`；`settings_screen.dart` 角标 `v0.9.12`。
- **用户反馈**：历史记录里题干/解答仍原样显示 `\(...\)`、`\mathbf`、`\overrightarrow` 等，
  说明这些页面未走解析；要求提示词统一格式、软件全面适配。
- **根因**：
  1. 历史页题干、答案、解答用的是纯 `Text`/`SelectableText`，从未经过 Markdown/LaTeX 渲染；
  2. `latexToUnicode()` 未覆盖模型常用命令：`\overrightarrow`、`\mathbf`、`\mathbb`、
     `\begin{cases}`、`\left|`、`\overline` 等，未知命令会残留命令名与花括号。
- **修复**：
  - 历史页：展开态题干/答案/解答统一走 `LatexRenderer`；折叠态两行摘要先 `latexToUnicode`；
  - 知识点「相关错题」与答案库列表摘要同样做 LaTeX→Unicode；
  - `latexToUnicode` 增强：向量/箭头（组合字符 `⃗`）、重音（`hat/bar/tilde/vec/overline`）、
    `\mathbb/\mathcal`、`\begin/\end` 环境、`\left|/\right|`、`\overset`、`\not`、
    `\ldots/\cdots` 等；新增未知命令兜底（`\foo{bar}` → `bar`），并补全裸公式识别列表；
  - 提示词统一：`systemPrompt` / `documentSplitPrompt` 明确要求 answer/solution 使用
    **Markdown 排版 + `$...$` 包裹的标准 LaTeX**，禁止 `\(...\)`、`\[...\]`、HTML、代码块。
- **验证**：`flutter test` 11 项全通过（新增向量/花括号环境/未知命令兜底 3 组）；
  `flutter analyze` 无 error/warning（133 info）。
- **环境**：本会话 `/workspace/.toolchain` 再次被整体重置，重建 Flutter 3.47.1（Tencent 镜像）、
  cmdline-tools、platform-35/36、build-tools 36、NDK 28.2、cmake 3.22.1；
  cmdline-tools 与 platform 包改走 `https://mirrors.cloud.tencent.com/AndroidSDK/`，下载更快。
- **发布（双端）**：`v0.9.12` Pre-Release 上传 `app-0.9.12.apk`；同步 `feature/windows-support`
  触发 Actions 构建 `stdeel-setup-0.9.12.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.12
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.13（✅ 双端构建并发布，小版本：0.9.12 → c 位 +1，LaTeX 全量容错）
- **版本**：`pubspec.yaml version: 0.9.13+40`；`settings_screen.dart` 角标 `v0.9.13`。
- **用户反馈**：答案里仍有 `2sqrt2`、`frac32`、`mathbf e₁`、`timesA⃗`、`**2**` 等未解析。
- **根因（三类）**：
  1. **模型用 TeX 单 token 参数**：`\frac32`、`\sqrt2`、`\mathbf e`（不带花括号是合法 TeX），
     旧解析只认 `{...}`，兜底后残留 `frac32` / `sqrt2` / `mathbf`；
  2. **替换顺序导致命令粘连**：`\times\overrightarrow{A}` 先替换向量 → `\timesA⃗`，
     `\times` 被读成不存在的 `timesA`；
  3. **JSON 未转义反斜杠**：模型把 `\frac`/`\beta` 直接写进 JSON 字符串时，`\f`/`\b`/`\t`/`\n`
     会变成控制字符（方框/空白），`\sqrt` 等非法转义则整题解析失败。
- **修复**：
  - 新增 `_replaceCommandArgs`：同时支持 `{...}` 与单 token 参数（`\frac32`、`\frac ab`、`\mathbf e`、
    `\sqrt2`、`\sqrt \alpha`）；覆盖 frac/sqrt/向量/重音/mathbb/mathcal/overset/字体命令/binom/href；
  - 符号命令（`\times`、`\cdot`、`\le`…）改为**先于**结构替换执行，杜绝命令名与后续字符粘连；
  - `_inline` 的 `$...$` 公式段转换后仍走 Markdown 行内解析（修复 `$**2**$`、`$**(frac32...)**$` 原样显示）；
  - 新增 `lib/utils/latex_commands.dart`：`repairLatexEscapesInJson()` 在 jsonDecode 前修复未转义
    LaTeX 反斜杠（区分合法 `\n`/`\uXXXX` 与 LaTeX 命令），接入 `AiService._parseAnswer`、
    流式 SSE 帧解析、`DocumentSplitService`；
  - 补充 `array/tabular` 列格式参数、`\tag*`、`\bigl/\bigr`、`\binom`、`\href`、`\mathop` 等命令。
- **验证**：`flutter test` 15 项全通过（新增单 token 参数、残余命令抢救、命令粘连、JSON 反斜杠修复 4 组）；
  `flutter analyze` 无 error/warning（133 info）。
- **环境**：会话重启会清空仓库内 `.toolchain`，改为持久目录 **`/root/.toolchain`**；
  `scripts/build-release.sh` 优先使用该目录（并自动建 `.toolchain` 软链），
  SDK 安装/修复走 Tencent 镜像；内置 platform-36 损坏自愈。
- **发布（双端）**：`v0.9.13` Pre-Release 上传 `app-0.9.13.apk`；同步 `feature/windows-support`
  触发 Actions 构建 `stdeel-setup-0.9.13.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.13
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.14（✅ 双端构建并发布，小版本：0.9.13 → c 位 +1，同步契约对齐 + API Key 上云修复）
- **版本**：`pubspec.yaml version: 0.9.14+41`；`settings_screen.dart` 角标 `v0.9.14`。
- **后端反馈（`frontend-todo.md`）**：云端 216 条记录 `knowledge_points` 全空、`created_at` 全挤在同一秒；
  另用户反馈 API Key 实际从未上传到后端。
- **根因**：
  1. 单条补传（形态 B）根本没带 `knowledge_points`；批量上传也没有 `created_at`；
  2. 设置页绑定账号后调用的是 `syncUserApiKeys(const [])`——空数组在前端直接短路返回 true，
     等于**从未发起请求**；且 Key 同步只在启动时执行，绑定后不重启就永远不会上传。
- **修复**：
  - `POST /solve-records` 形态 A：`questions[]` 带 `knowledge_points`（取本地落库值）与每题 `created_at`，
    顶层再带一份 `created_at`；形态 B 补上 `knowledge_points` 数组与原始 `created_at`（UTC ISO-8601）；
  - `SettingsProvider`：`_syncAccountApiKeys` 改为公开 `syncAccountApiKeys()`，`_persist()`（新增/修改/
    删除供应商与模型、导入备份）后自动同步；`setUsername` 绑定成功立即上传；设置页绑定后改用真实 Key 上传；
  - `systemPrompt`：知识点要求同时给出**章节级 + 考点级**（并列出数学章节标准用词），禁止空数组。
- **验证**：`flutter test` 15 项全通过；`flutter analyze` 无 error/warning（132 info）。
- **环境**：会话重启再次清空 `/root/.toolchain`，按同样流程重建 Flutter/Android SDK（Tencent 镜像）。
- **发布（双端）**：`v0.9.14` Pre-Release 上传 `app-0.9.14.apk`；同步 `feature/windows-support`
  触发 Actions 构建 `stdeel-setup-0.9.14.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.14
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.9.15（✅ 双端构建并发布，小版本：0.9.14 → c 位 +1，同步 v2：全量上行 + 去重 + 增量下行）
- **版本**：`pubspec.yaml version: 0.9.15+42`；`settings_screen.dart` 角标 `v0.9.15`。
- **用户反馈**：后端清空数据库后，手动同步提示"成功"但上传/回写均为 0 条。
- **根因**：手动同步只上传 `synced=false` 的记录（清库后本地全部为 true → 0 条）；
  且下行按旧 `remoteId` 匹配，后端清库后旧 id 全部失效。
- **后端对齐**：见 `docs/backend_requirements.md` §11（`POST /solve-records/bulk` + 去重键 +
  `GET` 的 `all/updated_since/limit/cursor/include_deleted/server_time`）。
- **前端改动**：
  - 新增 `lib/utils/sync_keys.dart`：`client_ref = device_id:local_id`、
    `content_key = sha256(规范化题干|解题时间毫秒)`；
  - `SyncService.syncAll()`：墓碑重试 → **全量分批（100/批）上行**（bulk，旧后端自动退化为逐条）→
    按返回映射覆盖本地 `remoteId` → 增量/全量下拉（分页 + 删除列表），并保存 `last_sync_at`；
  - 下行防重复：`remoteId` 未命中时用「题干 + 解题时间」兜底命中本地同一条，只写回新 id；
  - `SolveRecordDao`：`markUnsynced`、`deleteByRemoteId`、`findByQuestionAndTime`；
  - `BackendApi`：`getDeviceId`、`bulkUploadSolveRecords`、`fetchSolveRecordPage`、`last_sync_at`；
  - 设置页同步结果：`上传 X 条（新建 a、更新 b、重复 c）、失败 d、回写 e、删除 f`。
- **验证**：`flutter test` 16 项全通过（新增同步键单测）；`flutter analyze` 无 error/warning（132 info）。
- **环境**：会话重启再次清空 `/root/.toolchain`，按流程重建 Flutter + Android SDK。
- **发布（双端）**：`v0.9.15` Pre-Release 上传 `app-0.9.15.apk`；同步 `feature/windows-support`
  触发 Actions 构建 `stdeel-setup-0.9.15.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.9.15
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.10.1（✅ 双端构建并发布，小中位调整：0.9.15 → 0.10.1，设置页信息架构重组）
- **版本**：`pubspec.yaml version: 0.10.1+43`；`settings_screen.dart` 角标 `v0.10.1`（用户指定版本号）。
- **需求**：设置页卡片合并重组，减少入口数量。
- **改动**：
  - 删除「账户」「存储与缓存」「故障码记录」三张独立卡片，由 8 张合并为 5 张；
  - 「后端与数据」= 启动核查情况 + 后端配置（公网/内网 + 连通性测试）+ 账户配置 +
    手动同步至后端 + 本地备份；
  - 「关于软件」（原「关于 / 更新」）= 缓存情况（图片缓存统计与清理）+ 故障码记录与日志导出 +
    GitHub 更新；
  - 新增 `_sectionTitle()` 分组小标题、`_buildIntegrityBanner()`、`_buildImageCache()`，
    卡片摘要显示「公网通道 · 用户名」「版本 v0.10.1 · 缓存 xx MB」。
- **验证**：`flutter test` 16 项全通过；`flutter analyze` 无 error/warning。
- **发布（双端）**：`v0.10.1` Pre-Release 上传 `app-0.10.1.apk`；同步 `feature/windows-support`
  触发 Actions 构建 `stdeel-setup-0.10.1.exe` 同 tag。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.10.1
- 收尾：删除 `android/upload-keystore.jks`、`android/key.properties`，保持 main 干净。

### v0.10.2（✅ 双端 CI 构建并发布，小版本：0.10.1 → c 位 +1，Android 构建迁移到 GitHub Actions）
- **版本**：`pubspec.yaml version: 0.10.2+44`；`settings_screen.dart` 角标 `v0.10.2`。
- **改动**：
  - 新增 `.github/workflows/build-android.yml`：推送 `v<版本号>` tag 触发，从 Secrets 解码签名，
    构建后断言「仅 v2 签名」，自动上传 APK 到同 tag Release；
  - 移除 `android/gradle.properties` 中硬编码的沙箱代理 `127.0.0.1:18080`（曾导致 CI `Connection refused`）；
    `scripts/build-release.sh` 改为代理端口可达时才临时注入；
  - `AGENTS.md` 的签名保管与发布流程同步改为「Secrets / CI」。
- **CI 结果**：`build-android` run `48512419816` 成功（22m32s）；`build-windows` run `48518969449` 成功（4m0s）。
- **签名校验**：`v1=false`、`v2=true`、`v3=false`；证书 SHA-256 `ed7379e8…bf933`；无 `META-INF/*.RSA`。
- **产物**：`app-0.10.2.apk`（72MB）+ `stdeel-setup-0.10.2.exe`（20MB），同 tag `v0.10.2`（Pre-Release）。
  - 链接：https://github.com/IFFCheckPass/STDeel/releases/tag/v0.10.2

### v0.10.4（本地 Android 测试包，未发布）

- 在 Windows 上使用 Flutter 3.47.1、Dart 3.13.1、JDK 17、Gradle 9.3.1、Android SDK 36、Build Tools 36.0.0、NDK 28.2.13676358 和 CMake 3.22.1。设置 `JAVA_HOME`、`ANDROID_HOME`，将 Flutter 和 platform-tools 加入 `PATH`。
- 复制工程到临时目录。仅在副本中改用 pub.dev、Google Maven、Maven Central 和已校验的本地 Gradle 发行包，将插件构建脚本统一到项目的 AGP 9.1.0 与 Kotlin 2.4.0。当 Pub 缓存和工程在不同盘符时，在副本的 `android/gradle.properties` 添加 `kotlin.incremental=false`，避免 Kotlin 跨盘增量缓存异常。运行 `flutter pub get`。Dart 包 `sqlite3` 3.8.0 的 Android 原生库下载中断后，按包内 `asset_hashes.dart` 的 SHA-256 校验各 ABI 文件，再放入对应构建缓存。
- 在副本中将应用 ID 设为 `com.stdeel.steel.qa`、名称设为「思谛测试」。使用本机 Android 调试签名，关闭 v1、v3、v4，仅开启 v2。正式版配置保持原样。此包与正式版数据隔离，不用于覆盖安装。
- 执行 `flutter test --no-pub`、`flutter analyze --no-pub --no-fatal-infos`、`flutter build apk --release --no-pub --target-platform=android-arm,android-arm64,android-x64`。用 `apksigner verify --verbose --print-certs` 校验签名，用 `aapt dump badging` 核对包名和版本。
- 产物保存在 `build/app/outputs/flutter-apk/qa/app-0.10.4.apk`。只做本地安装测试，无上传步骤。
