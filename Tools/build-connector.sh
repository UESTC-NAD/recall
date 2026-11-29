#!/bin/bash
# 编「记得」的连接器：让 Claude 能读资料、往待审里放东西（见 Connector/main.swift）。
# 跟测试一个编法：模型层 + Store 层 + 一个入口文件，不经过 Xcode。
# 用法：./Tools/build-connector.sh [输出路径]，默认 build/connector/recall-connector
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-build/connector/recall-connector}"
mkdir -p "$(dirname "$OUT")"

"$(xcrun -f swiftc)" -sdk "$(xcrun --show-sdk-path)" \
    -target arm64-apple-macos14.0 \
    -swift-version 5 -O -parse-as-library \
    -o "$OUT" \
    Recall/Model/*.swift \
    Recall/Store/*.swift \
    Connector/main.swift \
    Connector/Oxford.swift
echo "$OUT"
