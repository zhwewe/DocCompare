#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT="$PROJECT_DIR/DocCompare.xcodeproj"
BUILD_DIR="$PROJECT_DIR/.build"
APP="$BUILD_DIR/Build/Products/Release/DocCompare.app"

echo "==> 检查环境"
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "错误：未找到 xcodebuild，请先安装 Xcode 并执行：sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi

echo "==> 清理旧构建"
rm -rf "$BUILD_DIR"

echo "==> 编译 DocCompare (Release)"
xcodebuild \
  -project "$PROJECT" \
  -scheme DocCompare \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Manual \
  ONLY_ACTIVE_ARCH=NO \
  build

if [ ! -d "$APP" ]; then
  echo "错误：编译成功但未找到 $APP"
  exit 1
fi

echo "==> 编译完成: $APP"
echo "==> 正在启动…"
open "$APP"
