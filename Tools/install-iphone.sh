#!/bin/bash
# 装到用数据线连着的 iPhone 上。
#
# 用的是免费 Apple ID 的签名（用户 2026-10-16 选的，没买开发者账号）：
# **装上 7 天后手机上就打不开了**，到时候连上线再跑一遍这个脚本就行。
# 重装不丢东西：题库和进度在 iCloud 云盘那个「记得」文件夹里，手机上选文件夹的那个记录也留着
# （前提是 bundle id 不变 —— 下面那个 BUNDLE 别改，一改手机就当成另一个 App，要重新选文件夹）。
#
# 第一次之前要做的（都是人做，脚本不碰账号）：
#   1. Xcode → 设置 → Accounts → 左下角 + → 登录 Apple ID
#   2. iPhone 连上线，手机上点「信任这台电脑」
#   3. iPhone：设置 → 隐私与安全性 → 开发者模式 → 打开（手机会重启）
#   4. 装完第一次打开前：设置 → 通用 → VPN 与设备管理 → 点你的 Apple ID → 信任
set -euo pipefail
cd "$(dirname "$0")/.."

# 免费账号不能用 com.example 开头的（那是保留的），得是一个别人没用过的名字。
# 只对 iPhone 这一份生效；Mac 那份还是 com.example.Recall（连接器按它找设置）。
# 换成你自己的：RECALL_BUNDLE=com.你的名字.recall ./Tools/install-iphone.sh
BUNDLE="${RECALL_BUNDLE:-io.github.$(whoami | tr -cd 'a-zA-Z0-9').recall}"

# ── 用哪个签名身份（Xcode 里登录的那个 Apple ID 的「个人团队」）──
# 新版 Xcode 不一定把团队编号存在偏好设置里，读不出来时用环境变量 RECALL_TEAM 指定
# （Xcode 里选「Personal Team」后，在工程的 Signing 页能看到那串十位编号）。
TEAM="${RECALL_TEAM:-}"
if [ -z "$TEAM" ]; then
  TEAM=$(defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -I -c '
import plistlib, sys
try:
    prefs = plistlib.loads(sys.stdin.buffer.read())
except Exception:
    sys.exit(0)
found = []
def walk(x):
    if isinstance(x, dict):
        if "teamID" in x:
            found.append((not x.get("isFreeProvisioningTeam", False), x["teamID"]))
        for v in x.values(): walk(v)
    elif isinstance(x, list):
        for v in x: walk(v)
walk(prefs)
# 有个人团队（免费的）就用它
found.sort()
print(found[0][1] if found else "")
')
fi
if [ -z "$TEAM" ]; then
  echo "❌ Xcode 里还没登录 Apple ID。"
  echo "   打开 Xcode → 设置（⌘,）→ Accounts → 左下角 + → Apple ID，登录完再跑一次。"
  echo "   已经登录了还读不出来的话：RECALL_TEAM=你的团队编号 ./Tools/install-iphone.sh"
  exit 1
fi

# ── 找连着的 iPhone ──
LIST=$(mktemp)
trap 'rm -f "$LIST"' EXIT
xcrun devicectl list devices --json-output "$LIST" > /dev/null 2>&1 || true
read -r UDID NAME < <(python3 -I - "$LIST" <<'EOF'
import json, sys
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    devices = []
for d in devices:
    hw = d.get("hardwareProperties", {})
    if hw.get("platform") == "iOS" and hw.get("udid"):
        print(hw["udid"], d.get("deviceProperties", {}).get("name", "iPhone").replace(" ", "_"))
        break
EOF
) || true
if [ -z "${UDID:-}" ]; then
  echo "❌ 没找到 iPhone。用数据线连上，手机解锁，弹出「要信任这台电脑吗」就点信任，然后再跑一次。"
  exit 1
fi
echo "▸ 装到「${NAME//_/ }」上…"

# ── 编、签名、装 ──
xcodebuild -project Recall.xcodeproj -scheme Recall -configuration Release \
           -destination "platform=iOS,id=${UDID}" \
           -derivedDataPath ./build \
           -allowProvisioningUpdates \
           DEVELOPMENT_TEAM="$TEAM" \
           PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE" \
           CODE_SIGN_STYLE=Automatic \
           build > /tmp/recall-iphone-build.log 2>&1 \
  || { echo "❌ 构建没过，日志：/tmp/recall-iphone-build.log"; grep -E "error:" /tmp/recall-iphone-build.log | head -10; exit 1; }

APP="build/Build/Products/Release-iphoneos/Recall.app"
[ -d "$APP" ] || { echo "❌ 找不到构建产物：${APP}"; exit 1; }

xcrun devicectl device install app --device "$UDID" "$APP" > /tmp/recall-iphone-install.log 2>&1 \
  || { echo "❌ 装不上去，日志：/tmp/recall-iphone-install.log"; tail -15 /tmp/recall-iphone-install.log; exit 1; }

echo "✅ 装好了。$(date -v+7d '+%-m 月 %-d 日')前后手机上会打不开，到时候连上线再跑一次这个脚本。"
