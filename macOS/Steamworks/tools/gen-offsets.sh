#!/bin/bash
#
# 生成 Steam 结构体字段偏移（用 C++ 编译器算，不要手写）
#
# 为什么必须用编译器算：
#   SteamUGCDetails_t 里 m_rgchTitle 有 8000 字节、m_rgchDescription 有 8000 字节，
#   其后的字段偏移（如 m_ulSteamIDOwner = 8156）无法可靠手算，写错会静默读出乱码。
#   历史上我们就把字段顺序记错过。
#
# 用法：./Steamworks/tools/gen-offsets.sh
# 输出：Steamworks/tools/offsets/offsets.txt（供实现时对照）

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SDK="$ROOT/Steamworks/sdk"
DIR="$ROOT/Steamworks/tools/offsets"

if [ ! -d "$SDK/public/steam" ]; then
    echo "❌ 找不到 SDK 头文件：$SDK/public/steam"
    exit 1
fi

cd "$DIR"
echo "▸ 编译（需要 C++，SDK 头文件是 C++ 的）..."
clang++ -I"$SDK/public" -o off off.cpp

echo "▸ 生成偏移..."
./off | tee offsets.txt

echo
echo "✅ 已写入 $DIR/offsets.txt"
echo "   实现时请直接引用这些数值，不要重新手算。"
