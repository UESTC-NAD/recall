#!/bin/bash
# 跑模型层的测试。不用打开 Xcode，几秒钟出结果。
#
# 测的是「说出来容易、写错了也看不出来」的那些规则：
# 两条轨会不会互相污染、新学的是不是真要连着两次「认识」才放走、
# 练的错题会不会在本轮内重问。
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

SDK=$(xcrun --show-sdk-path)
SWIFTC=$(xcrun -f swiftc)

"$SWIFTC" -sdk "$SDK" \
    -target arm64-apple-macos14.0 \
    -swift-version 5 \
    -o "$OUT/tests" \
    Recall/Model/*.swift \
    Recall/Store/*.swift \
    Tests/e2e.swift \
    Tests/marks.swift \
    Tests/sync.swift \
    Tests/letters.swift \
    Tests/main.swift

"$OUT/tests"

# 「问一下」里画图的那份 JS（算式、区间、集合式、取样）+ 提示词里的例子画不画得出来
node Tests/figures.test.mjs
