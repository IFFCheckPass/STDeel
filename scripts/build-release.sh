#!/usr/bin/env bash
#
# 思谛 STDeel — 全自动环境自愈 + 打包签名 + 发布脚本
#
# 用法：
#   scripts/build-release.sh [版本号]     # 版本号默认读取 pubspec.yaml 的 version
#
# 作用（按 AGENTS.md 的“编译环境自愈”规则）：
#   1) 若工具链缺失则自主安装 Flutter SDK 与 Android SDK
#   2) 准备签名文件（本地 android/ 或环境变量中的 Base64，不存仓库）
#   3) pub get → build_runner 生成代码 → analyze → 签名构建 APK
#   4) 产物改名为 app-<版本号>.apk
#   5) 按版本规则上传 GitHub Release / Pre-Release
#   6) 将整条环境准备与编译过程回写 docs/BUILD.md
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# ---------- 0. 确保 JDK 17 ----------
# 默认 JDK（可能是 25）会导致 Kotlin 编译守护进程挂起，需 JDK 17。
# 动态解析：优先环境里可用的 17，否则在常见安装目录（mise/sdkman/usr/lib）中查找。
# 严禁在 android/gradle.properties 硬编码绝对路径（跨环境会失效）。
pick_jdk17() {
  # 若当前 JAVA_HOME 已是 17，直接用
  if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ]; then
    case "$("$JAVA_HOME/bin/java" -version 2>&1 | head -1)" in
      *'"17.'*|*'openjdk version "17'*) echo "$JAVA_HOME"; return 0 ;;
    esac
  fi
  for base in /root/.local/share/mise/installs/java /usr/lib/jvm \
              "$HOME/.sdkman/candidates/java" /opt/java; do
    [ -d "$base" ] || continue
    for d in "$base"/*17*; do
      if [ -x "$d/bin/java" ]; then echo "$d"; return 0; fi
    done
  done
  return 1
}
if JDK17="$(pick_jdk17)"; then
  export JAVA_HOME="$JDK17"
  echo "==> 使用 JDK17: $JAVA_HOME"
else
  echo "!! 未找到 JDK 17，将使用默认 JDK（可能导致 Kotlin 编译挂起）"
fi

# ---------- 0.5 Gradle 仓库镜像（规避 Maven Central 429 限流） ----------
# Flutter 内置构建 / 插件解析会走官方仓库，公共网络常被限流(429)导致构建失败。
# 写入全局 init.gradle 强制走阿里云镜像（仅构建环境，不进入仓库、不影响应用数据）。
mkdir -p "$HOME/.gradle"
cat > "$HOME/.gradle/init.gradle" <<'GRADLE_INIT'
def applyMirrors = { repos ->
    repos.clear()
    repos.maven { url = uri('https://maven.aliyun.com/repository/google') }
    repos.maven { url = uri('https://maven.aliyun.com/repository/public') }
    repos.maven { url = uri('https://maven.aliyun.com/repository/central') }
    repos.maven { url = uri('https://maven.aliyun.com/repository/gradle-plugin') }
}
def addMirrors = { repos ->
    repos.maven { url = uri('https://maven.aliyun.com/repository/google') }
    repos.maven { url = uri('https://maven.aliyun.com/repository/public') }
    repos.maven { url = uri('https://maven.aliyun.com/repository/central') }
    repos.maven { url = uri('https://maven.aliyun.com/repository/gradle-plugin') }
}
beforeSettings { settings ->
    applyMirrors(settings.pluginManagement.repositories)
    applyMirrors(settings.buildscript.repositories)
    addMirrors(settings.dependencyResolutionManagement.repositories)
}
allprojects { p ->
    applyMirrors(p.buildscript.repositories)
}
GRADLE_INIT

# 环境变量
# 沙箱环境会在会话重启时把仓库目录恢复成 git 状态并清空未跟踪文件，
# 因此工具链优先放在**仓库外**的持久目录 /root/.toolchain；
# 本地开发机没有该目录时再回退仓库内 .toolchain/ 与系统路径。
TC="/root/.toolchain"
if [ ! -d "$TC/flutter" ] && [ -d "$ROOT/.toolchain/flutter" ]; then
  TC="$ROOT/.toolchain"
fi
if [ -d "$TC/android/platforms" ]; then
  export ANDROID_HOME="${ANDROID_HOME:-$TC/android}"
else
  export ANDROID_HOME="${ANDROID_HOME:-/opt/android}"
fi
export ANDROID_SDK_ROOT="$ANDROID_HOME"
if [ -x "$TC/flutter/bin/flutter" ]; then
  export PATH="$TC/flutter/bin:$PATH"
fi
# pub.dev / storage.googleapis.com 在本构建网络下会长时间无响应（挂起在 Downloading packages），
# 官方中国镜像实测秒级返回，故默认使用镜像（CI 上可用同名环境变量覆盖回官方源）。
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://mirrors.cloud.tencent.com/flutter}"

# 解析版本号（默认取 pubspec.yaml）
VERSION="$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | tr -d ' ')"
VERSION="${1:-$VERSION}"
# 剥离 +<build> 构建号，Release tag / 产物名只保留 主.次.补丁（如 0.7.6+23 -> 0.7.6）
VERSION="${VERSION%%+*}"
APP_NAME="app-${VERSION}.apk"
REPO="${GITHUB_REPOSITORY:-}"
echo "==> 版本: $VERSION  产物: $APP_NAME  仓库: ${REPO:-<from gh>}"

# ---------- 1. 确保 Flutter ----------
if ! command -v flutter >/dev/null 2>&1; then
  echo "==> 未检测到 flutter，开始安装 Flutter SDK（持久目录 $TC）..."
  mkdir -p "$TC"
  if [ ! -f "$TC/flutter.tar.xz" ]; then
    curl -L -C - --http1.1 --retry 6 --retry-all-errors \
      -o "$TC/flutter.tar.xz" \
      "${FLUTTER_STORAGE_BASE_URL}/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz"
  fi
  tar -xf "$TC/flutter.tar.xz" -C "$TC"
  export PATH="$TC/flutter/bin:$PATH"
fi
command -v flutter >/dev/null 2>&1 || { echo "flutter 安装失败"; exit 1; }
# 仓库内兼容软链（本地开发时习惯用 .toolchain/，重启后被清掉也不影响 /root）
if [ ! -e "$ROOT/.toolchain" ]; then
  ln -s "$TC" "$ROOT/.toolchain" 2>/dev/null || true
fi
flutter config --no-analytics

# ---------- 2. 确保 Android SDK ----------
if [ ! -d "$ANDROID_HOME/cmdline-tools/latest" ]; then
  echo "==> 安装 Android cmdline-tools ..."
  mkdir -p "$ANDROID_HOME/cmdline-tools"
  curl -L -o "$ANDROID_HOME/cmdline-tools/clt.zip" \
    "https://mirrors.cloud.tencent.com/AndroidSDK/commandlinetools-linux-11076708_latest.zip"
  (cd "$ANDROID_HOME/cmdline-tools" && unzip -q clt.zip && mv cmdline-tools latest && rm -f clt.zip)
fi
SDKMGR="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
# flutter 探测所需版本，再安装平台/构建工具/NDK
# 首次运行 sdkmanager --list 需下载仓库索引，可能瞬时失败，做一次重试兜底
SDK_PKGS=""
for _try in 1 2; do
  SDK_PKGS="$("$SDKMGR" --list 2>/dev/null | grep -oE 'platforms;android-[0-9]+' | sort -V | tail -1 || true)"
  [ -n "$SDK_PKGS" ] && break
  sleep 3
done
SDK_PKGS="${SDK_PKGS:-platforms;android-34}"
echo "$SDK_PKGS" "platform-tools" "build-tools;36.0.0" \
  "cmake;3.22.1" "ndk;28.2.13676358" | xargs -n1 "$SDKMGR" --install 2>&1 || true
yes | "$SDKMGR" --licenses >/dev/null 2>&1 || true

# sdkmanager 偶发下载损坏（platform 目录只有几 KB、缺 android.jar），
# 表现为 Gradle 卡在 "Preparing Install Android SDK Platform 36"。用 Tencent 镜像修复。
if [ ! -f "$ANDROID_HOME/platforms/android-36/android.jar" ]; then
  echo "==> 修复 platform-36（sdkmanager 下载可能不完整）..."
  mkdir -p "$ANDROID_HOME/platforms"
  curl -L --retry 4 -o /tmp/platform-36.zip \
    "https://mirrors.cloud.tencent.com/AndroidSDK/platform-36_r02.zip"
  rm -rf /tmp/p36 "$ANDROID_HOME/platforms/android-36"
  mkdir -p /tmp/p36
  (cd /tmp/p36 && unzip -q -o /tmp/platform-36.zip)
  mv /tmp/p36/android-36 "$ANDROID_HOME/platforms/android-36"
  rm -rf /tmp/p36 /tmp/platform-36.zip
fi

# ---------- 3. 取签名文件（不存仓库） ----------
echo "==> 准备签名文件（本地 android/ 或 Actions Secrets）"
if [ ! -f android/upload-keystore.jks ] || [ ! -f android/key.properties ]; then
  if [ -n "${ANDROID_KEYSTORE_BASE64:-}" ] && [ -n "${ANDROID_KEY_PROPERTIES_BASE64:-}" ]; then
    printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 -d > android/upload-keystore.jks
    printf '%s' "$ANDROID_KEY_PROPERTIES_BASE64" | base64 -d > android/key.properties
    echo "已从环境变量解码签名文件。"
  else
    echo "!! 缺少签名文件：请把 upload-keystore.jks 与 key.properties 放入 android/，"
    echo "   或设置 ANDROID_KEYSTORE_BASE64 / ANDROID_KEY_PROPERTIES_BASE64。"
    exit 1
  fi
else
  echo "已检测到本地签名文件。"
fi

# ---------- 4/5. 构建 ----------
echo "==> 临时启用 release 签名（gradle.properties 注入 signingEnabled=true，构建后恢复）"
# android/app/build.gradle.kts 的 release 签名以 project.hasProperty("signingEnabled") 为准；
# gradle.properties 中的键即 Gradle 项目属性，注入后即启用正式签名。
cp android/gradle.properties /tmp/gradle.properties.bak
printf '\n# 临时注入：启用 release 签名（构建后由脚本恢复）\nsigningEnabled=true\n' >> android/gradle.properties
trap 'cp /tmp/gradle.properties.bak android/gradle.properties 2>/dev/null || true' EXIT
# 受限沙箱网络需要本地代理（CI / 普通环境不注入，避免 Connection refused）
if (echo > /dev/tcp/127.0.0.1/18080) 2>/dev/null; then
  printf '\nsystemProp.http.proxyHost=127.0.0.1\nsystemProp.http.proxyPort=18080\nsystemProp.https.proxyHost=127.0.0.1\nsystemProp.https.proxyPort=18080\n' >> android/gradle.properties
  echo "==> 已注入本地代理 127.0.0.1:18080"
fi

echo "==> pub get / 生成代码 / 分析 / 构建"
flutter pub get
dart run build_runner build --delete-conflicting-outputs
# 只阻塞 error/warning；info 级（如 withOpacity 弃用提示）不阻断构建。
# 注：flutter analyze 只要存在任意 issue 就返回非零，故以日志中的 error/warning 为准。
flutter analyze --no-fatal-infos > /tmp/analyze.log 2>&1 || true
if grep -qE " (error|warning) •" /tmp/analyze.log; then
  echo "!! flutter analyze 发现 error/warning，终止构建"
  tail -20 /tmp/analyze.log
  exit 1
fi
grep -E "issues found" /tmp/analyze.log || true
flutter build apk --release

# ---------- 6. 产物改名为 app-<版本号>.apk ----------
cp build/app/outputs/flutter-apk/app-release.apk "$APP_NAME"
echo "==> 产物: $APP_NAME"

# ---------- 6.5 签名强制校验（AGENTS.md「APK 签名方案强制规则」） ----------
# 必须为「仅 v2」且证书 CN=STDeel。不校验直接发布 = 历史踩过的荣耀 30 安装失败。
# 校验不通过一律终止，绝不带病发布。
APKSIGNER="$(ls "$ANDROID_HOME"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1 || true)"
if [ -z "$APKSIGNER" ]; then
  echo "!! 未找到 apksigner，无法校验签名方案，终止发布（防止带病发布）"
  exit 1
fi
echo "==> 校验签名方案（必须仅 v2）"
VERIFY_OUT="$("$APKSIGNER" verify --print-certs "$APP_NAME" 2>&1 || true)"
if ! echo "$VERIFY_OUT" | grep -q "Verified using v2 scheme (APK Signature Scheme v2): true"; then
  echo "!! v2 签名缺失或未通过，终止发布"
  echo "$VERIFY_OUT"
  exit 1
fi
if echo "$VERIFY_OUT" | grep -q "Verified using v1 scheme (JAR signing): true"; then
  echo "!! 产物含 v1 签名（违反仅 v2 规则），终止发布"
  echo "$VERIFY_OUT"
  exit 1
fi
if echo "$VERIFY_OUT" | grep -q "Verified using v3 scheme (APK Signature Scheme v3): true"; then
  echo "!! 产物含 v3 签名（违反仅 v2 规则），终止发布"
  echo "$VERIFY_OUT"
  exit 1
fi
if ! echo "$VERIFY_OUT" | grep -q "CN=STDeel"; then
  echo "!! 证书不是 CN=STDeel，终止发布"
  echo "$VERIFY_OUT"
  exit 1
fi
echo "  -> 签名校验通过：仅 v2 + CN=STDeel"

# ---------- 7. 发布 ----------
# 0.5.1 < 1.0.0 -> Pre-Release；1.0+(a.b.0) -> Release；1.0+(a.b.c,c!=0) -> Pre-Release
PRE=""
MAJOR="${VERSION%%.*}"
echo "==> 发布判定：$VERSION"
if { [ "$MAJOR" -ge 1 ] && [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.0$ ]]; }; then
  echo "  -> 正式 Release"
else
  echo "  -> Pre-Release"
  PRE="--prerelease"
fi
REPO_ARG=""
if [ -n "$REPO" ]; then REPO_ARG="--repo $REPO"; fi
# 发布失败必须显式失败退出（旧实现只 echo 提示，脚本仍以 0 退出 → 误报"发布成功"）。
# 幂等处理：tag 已存在时改用 upload 覆盖同名资产。
if ! gh release create "v$VERSION" $PRE $REPO_ARG "$APP_NAME" 2>/tmp/release-err.log; then
  if grep -qi "already exists" /tmp/release-err.log; then
    echo "==> Release v$VERSION 已存在，改为覆盖上传资产"
    gh release upload "v$VERSION" "$APP_NAME" --clobber $REPO_ARG \
      || { echo "!! 资产上传失败：$(cat /tmp/release-err.log)"; exit 1; }
  else
    echo "!! 发布失败：$(cat /tmp/release-err.log)"
    exit 1
  fi
fi

# ---------- 8. 清理签名与临时文件，保持 main 干净 ----------
rm -f android/upload-keystore.jks android/key.properties
rm -f /tmp/build.gradle.kts.bak /tmp/signing.patch
echo "==> 完成。请在发布后按需把编号写入 docs/BUILD.md。"