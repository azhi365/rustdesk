#!/bin/bash
# RustDesk 一键重签脚本（macOS）
# 用途：升级 RustDesk 后修复「已损坏，无法打开」/ dyld Team ID 不匹配导致的闪退
#
# 用法：
#   ./rustdesk_resign.sh                       # 处理 /Applications/RustDesk.app 并启动
#   ./rustdesk_resign.sh /path/to/RustDesk.app # 处理指定路径
#   RUSTDESK_NO_OPEN=1 ./rustdesk_resign.sh    # 只重签，不启动
#   RUSTDESK_SKIP_TCC_PROMPT=1 ./rustdesk_resign.sh # 不自动打开录屏权限设置页
#
# 说明：脚本会退出正在运行的 RustDesk、清除隔离属性、保留原 entitlements 做本地 ad-hoc 重签，
#       校验通过后启动应用。不会改动其他应用或系统安全设置。

set -euo pipefail

APP="${1:-/Applications/RustDesk.app}"
PROC_PATTERN="$APP/Contents/MacOS/RustDesk"

if [[ ! -d "$APP" ]]; then
  echo "错误：找不到应用 $APP" >&2
  exit 1
fi

echo "目标应用：$APP"

# 1. 退出正在运行的 RustDesk，避免签名时文件被占用
if pgrep -f "$PROC_PATTERN" >/dev/null 2>&1; then
  echo "检测到 RustDesk 正在运行，尝试退出..."
  osascript -e 'tell application "RustDesk" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5; do
    pgrep -f "$PROC_PATTERN" >/dev/null 2>&1 || break
    sleep 1
  done
  if pgrep -f "$PROC_PATTERN" >/dev/null 2>&1; then
    echo "错误：RustDesk 仍在运行，请先手动退出后重试。" >&2
    exit 1
  fi
fi

ENT="$(mktemp "${TMPDIR:-/tmp}/rustdesk-ent.XXXXXX.plist")"
trap 'rm -f "$ENT"' EXIT

# 2. 清除隔离属性（Chrome/浏览器下载会写入）
xattr -cr "$APP"
echo "已清除隔离属性。"

# 3. 导出原 entitlements，尽量保持摄像头/麦克风/网络等权限不变
HAS_ENT=0
if codesign -d --entitlements ":$ENT" "$APP" >/dev/null 2>&1 && [[ -s "$ENT" ]]; then
  HAS_ENT=1
  echo "已导出原有 entitlements。"
else
  echo "提示：未获取到 entitlements，将沿用原签名默认权限。"
fi

# 4. 本地 ad-hoc 重签（保留 entitlements 时显式传入）
echo "正在重签，请稍候..."
if [[ "$HAS_ENT" -eq 1 ]]; then
  codesign --force --deep --sign - --entitlements "$ENT" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi

# 5. 严格校验签名，并再次清理重签过程中可能出现的隔离标记
codesign --verify --deep --strict "$APP"
xattr -cr "$APP"
echo "重签完成，签名校验通过。"

# 6. 重签会改变代码签名哈希，macOS 的录屏/辅助功能授权会失效。
#    提示用户重新授权（可用 RUSTDESK_SKIP_TCC_PROMPT=1 跳过）。
if [[ "${RUSTDESK_SKIP_TCC_PROMPT:-0}" != "1" ]]; then
  echo "注意：重签后签名已变更，若连接后卡在「等待画面传输」，"
  echo "请在 系统设置 → 隐私与安全性 → 屏幕录制 中删除旧的 RustDesk 条目后重新添加。"
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture" || true
fi

# 7. 启动应用（可用 RUSTDESK_NO_OPEN=1 跳过）
if [[ "${RUSTDESK_NO_OPEN:-0}" == "1" ]]; then
  echo "已跳过启动（RUSTDESK_NO_OPEN=1）。"
else
  open "$APP"
  echo "已启动 RustDesk。"
fi
