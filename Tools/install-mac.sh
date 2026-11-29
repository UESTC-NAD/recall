#!/bin/bash
# 重新构建 Mac 版并装进「应用程序」。
# 代码改动之后跑一次，然后从聚焦搜索（⌘空格）输入「记得」打开。
set -euo pipefail
cd "$(dirname "$0")/.."

BUILT_NAME="Recall.app"
# 装进「应用程序」时改成中文名：聚焦搜索按**文件名**建索引，
# 叫 Recall.app 的话搜「记得」是搜不出来的。
APP_NAME="记得.app"
DEST="/Applications"

echo "▸ 构建 Release…"
xcodebuild -project Recall.xcodeproj \
           -scheme Recall \
           -configuration Release \
           -destination 'platform=macOS' \
           -derivedDataPath ./build \
           CODE_SIGNING_REQUIRED=NO \
           CODE_SIGNING_ALLOWED=NO \
           build > /tmp/recall-build.log 2>&1 \
  || { echo "构建失败，日志：/tmp/recall-build.log"; tail -30 /tmp/recall-build.log; exit 1; }

BUILT="build/Build/Products/Release/${BUILT_NAME}"
[ -d "$BUILT" ] || { echo "找不到构建产物：${BUILT}"; exit 1; }

# 正在运行的话先退出，否则替换会失败。没在跑的话这句也不报错。
osascript -e 'quit app id "com.example.Recall"' 2>/dev/null || true
sleep 1

echo "▸ 安装到 ${DEST}…"
rm -rf "${DEST:?}/${APP_NAME}"
rm -rf "${DEST:?}/${BUILT_NAME}"
cp -R "$BUILT" "${DEST}/${APP_NAME}"
# 连接器跟着 App 一起装：Claude 那边登记的是这个路径，重装 App 不用重新登记。
echo "▸ 编连接器（让 Claude 能往待审里放东西）…"
mkdir -p "${DEST}/${APP_NAME}/Contents/Helpers"
./Tools/build-connector.sh "${DEST}/${APP_NAME}/Contents/Helpers/recall-connector" > /dev/null
cp Connector/抽题规矩.md "${DEST}/${APP_NAME}/Contents/Resources/"
xattr -cr "${DEST}/${APP_NAME}" 2>/dev/null || true
mdimport "${DEST}/${APP_NAME}" 2>/dev/null || true

echo "✅ 装好了。聚焦搜索（⌘空格）输入「记得」即可打开。"
echo "   题库和进度都在 ~/Library/Application Support/Recall/，不会被覆盖。"
