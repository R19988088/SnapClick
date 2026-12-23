#!/bin/bash

# SnapClick 重新编译并替换脚本
# 用途：编译新版本并替换正在运行的应用

set -e  # 遇到错误立即退出

echo "=========================================="
echo "  SnapClick 编译和替换工具"
echo "=========================================="
echo ""

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 项目路径
PROJECT_DIR="/Users/ddd/Documents/ai/SnapClick"
PROJECT_FILE="SnapClick.xcodeproj"
SCHEME="SnapClick"
CONFIGURATION="Release"
APP_NAME="SnapClick.app"
INSTALL_DIR="/Applications"

# 检查项目目录
echo "📁 检查项目目录..."
if [ ! -d "$PROJECT_DIR" ]; then
    echo -e "${RED}❌ 错误: 项目目录不存在: $PROJECT_DIR${NC}"
    exit 1
fi

cd "$PROJECT_DIR"
echo -e "${GREEN}✅ 项目目录: $PROJECT_DIR${NC}"
echo ""

# 检查 xcodebuild
echo "🔧 检查 Xcode 命令行工具..."
if ! command -v xcodebuild &> /dev/null; then
    echo -e "${RED}❌ 错误: 找不到 xcodebuild 命令${NC}"
    echo "请运行: xcode-select --install"
    exit 1
fi
echo -e "${GREEN}✅ Xcode 命令行工具已安装${NC}"
echo ""

# 停止正在运行的应用
echo "🛑 停止正在运行的 SnapClick..."
if pgrep -x "SnapClick" > /dev/null; then
    echo "   发现正在运行的 SnapClick 进程"
    killall SnapClick 2>/dev/null || true
    sleep 2

    # 确认是否已停止
    if pgrep -x "SnapClick" > /dev/null; then
        echo -e "${RED}❌ 无法停止 SnapClick，请手动退出应用${NC}"
        exit 1
    fi
    echo -e "${GREEN}✅ 已停止 SnapClick${NC}"
else
    echo "   SnapClick 未运行"
fi
echo ""

# 清理旧的构建
echo "🧹 清理旧的构建文件..."
rm -rf build/
echo -e "${GREEN}✅ 清理完成${NC}"
echo ""

# 开始编译
echo "⚙️  开始编译（Release 配置）..."
echo "   这可能需要几分钟时间..."
echo ""

xcodebuild \
    -project "$PROJECT_FILE" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination 'platform=macOS' \
    -derivedDataPath build/DerivedData \
    CODE_SIGNING_ALLOWED=NO \
    clean build 2>&1 | tee build.log

# 检查编译结果
if [ ${PIPESTATUS[0]} -ne 0 ]; then
    echo ""
    echo -e "${RED}❌ 编译失败！${NC}"
    echo "请查看 build.log 获取详细信息"
    exit 1
fi

echo ""
echo -e "${GREEN}✅ 编译成功！${NC}"
echo ""

# 查找编译好的应用
BUILT_APP="build/DerivedData/Build/Products/$CONFIGURATION/$APP_NAME"

if [ ! -d "$BUILT_APP" ]; then
    echo -e "${RED}❌ 错误: 找不到编译好的应用: $BUILT_APP${NC}"
    exit 1
fi

echo "📦 找到编译好的应用:"
echo "   $BUILT_APP"
echo ""

# 备份旧版本
if [ -d "$INSTALL_DIR/$APP_NAME" ]; then
    echo "💾 备份旧版本..."
    BACKUP_NAME="SnapClick_backup_$(date +%Y%m%d_%H%M%S).app"
    mv "$INSTALL_DIR/$APP_NAME" "$INSTALL_DIR/$BACKUP_NAME"
    echo -e "${GREEN}✅ 已备份到: $INSTALL_DIR/$BACKUP_NAME${NC}"
    echo ""
fi

# 复制新版本
echo "📋 复制新版本到 /Applications/..."
cp -R "$BUILT_APP" "$INSTALL_DIR/"

if [ $? -ne 0 ]; then
    echo -e "${RED}❌ 复制失败！${NC}"

    # 恢复备份
    if [ -d "$INSTALL_DIR/$BACKUP_NAME" ]; then
        echo "⚠️  正在恢复备份..."
        mv "$INSTALL_DIR/$BACKUP_NAME" "$INSTALL_DIR/$APP_NAME"
    fi
    exit 1
fi

echo -e "${GREEN}✅ 复制成功${NC}"
echo ""

# 移除隔离属性
echo "🔓 移除隔离属性..."
sudo xattr -dr com.apple.quarantine "$INSTALL_DIR/$APP_NAME" 2>/dev/null || {
    echo -e "${YELLOW}⚠️  需要管理员权限移除隔离属性${NC}"
}
echo -e "${GREEN}✅ 已移除隔离属性${NC}"
echo ""

# 启动应用
echo "🚀 启动 SnapClick..."
open "$INSTALL_DIR/$APP_NAME"
sleep 2

# 检查是否启动成功
if pgrep -x "SnapClick" > /dev/null; then
    echo -e "${GREEN}✅ SnapClick 已成功启动${NC}"
else
    echo -e "${YELLOW}⚠️  SnapClick 可能没有启动，请手动打开${NC}"
fi

echo ""
echo "=========================================="
echo -e "${GREEN}✅ 完成！${NC}"
echo "=========================================="
echo ""
echo "📝 后续操作："
echo "   1. 测试音频功能（拔插显示器连接线）"
echo "   2. 测试键盘功能（拔插显示器连接线）"
echo "   3. 参考测试指南: 快速测试指南.md"
echo ""
echo "📄 文件位置："
echo "   编译日志: $PROJECT_DIR/build.log"
echo "   备份应用: $INSTALL_DIR/$BACKUP_NAME"
echo ""

# 询问是否查看日志
read -p "是否查看编译日志的最后 20 行？(y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo ""
    echo "=== 编译日志 (最后 20 行) ==="
    tail -20 build.log
fi

echo ""
echo "完成！"
