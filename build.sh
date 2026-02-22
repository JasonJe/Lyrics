#!/bin/bash

# ============================================
# Lyrics App 打包脚本
# 用途：编译并打包 macOS 应用
# ============================================

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_NAME="Lyrics"
SCHEME="Lyrics"
CONFIGURATION="${CONFIGURATION:-Release}"

# 输出目录
OUTPUT_DIR="${SCRIPT_DIR}/build"
ARCHIVE_PATH="${OUTPUT_DIR}/${PROJECT_NAME}.xcarchive"
EXPORT_DIR="${OUTPUT_DIR}/export"

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# 自动生成版本号时间戳
update_build_version() {
    # 生成时间戳格式: YYYYMMDDHHMMSS
    local build_number=$(date +%Y%m%d%H%M%S)
    local info_plist="${SCRIPT_DIR}/Lyrics/Info.plist"
    
    log_info "更新构建版本号: ${build_number}"
    
    # 使用 PlistBuddy 更新 CFBundleVersion
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${build_number}" "${info_plist}" 2>/dev/null || {
        log_warning "无法更新 Info.plist，尝试添加新键"
        /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string ${build_number}" "${info_plist}"
    }
    
    # Touch 文件确保 Xcode 知道文件已更改
    touch "${info_plist}"
    
    log_success "版本号已更新: ${build_number}"
}

# 清理旧的构建文件
clean_build() {
    log_info "清理构建目录..."
    rm -rf "${OUTPUT_DIR}"
    rm -rf "${SCRIPT_DIR}/Lyrics.xcodeproj/xcuserdata"
    rm -rf "${SCRIPT_DIR}/DerivedData"
    xcodebuild clean -project "${SCRIPT_DIR}/${PROJECT_NAME}.xcodeproj" -scheme "${SCHEME}" -configuration "${CONFIGURATION}" 2>/dev/null || true
    log_success "清理完成"
}

# 编译构建
build_app() {
    log_info "开始构建 ${PROJECT_NAME} (${CONFIGURATION})..."
    
    # 获取当前版本号
    local build_number=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${SCRIPT_DIR}/Lyrics/Info.plist" 2>/dev/null || echo "1")
    
    # 构建，传递版本号
    xcodebuild \
        -project "${SCRIPT_DIR}/${PROJECT_NAME}.xcodeproj" \
        -scheme "${SCHEME}" \
        -configuration "${CONFIGURATION}" \
        -derivedDataPath "${OUTPUT_DIR}/DerivedData" \
        CURRENT_PROJECT_VERSION="${build_number}" \
        build
    
    if [ $? -ne 0 ]; then
        log_error "构建失败"
        exit 1
    fi
    
    log_success "构建完成"
}

# 创建 DMG 安装包（可选）
create_dmg() {
    local app_path="${OUTPUT_DIR}/DerivedData/Build/Products/${CONFIGURATION}/${PROJECT_NAME}.app"
    
    if [ ! -d "$app_path" ]; then
        # 尝试查找实际路径
        app_path=$(find "${OUTPUT_DIR}/DerivedData" -name "${PROJECT_NAME}.app" -type d | head -1)
    fi
    
    if [ ! -d "$app_path" ]; then
        log_error "找不到编译后的 .app 文件"
        exit 1
    fi
    
    log_info "应用路径: $app_path"
    
    # 创建 DMG
    local dmg_name="${PROJECT_NAME}-$(date +%Y%m%d_%H%M%S).dmg"
    local dmg_path="${OUTPUT_DIR}/${dmg_name}"
    
    log_info "创建 DMG 安装包..."
    
    # 使用 hdiutil 创建 DMG
    local temp_dmg="${OUTPUT_DIR}/temp.dmg"
    local volume_name="${PROJECT_NAME}"
    
    # 创建临时 DMG
    hdiutil create -srcfolder "$app_path" -volname "$volume_name" -fs HFS+ \
        -fsargs "-c c=64,a=16,e=16" -format UDRW "$temp_dmg"
    
    # 转换为压缩 DMG
    hdiutil convert "$temp_dmg" -format UDZO -imagekey zlib-level=9 -o "$dmg_path"
    
    # 删除临时文件
    rm -f "$temp_dmg"
    
    log_success "DMG 创建完成: $dmg_path"
    
    # 同时复制 .app 到输出目录
    local final_app_path="${OUTPUT_DIR}/${PROJECT_NAME}.app"
    cp -R "$app_path" "$final_app_path"
    log_success "应用复制完成: $final_app_path"
    
    # 显示文件大小
    local app_size=$(du -sh "$final_app_path" | cut -f1)
    local dmg_size=$(du -sh "$dmg_path" | cut -f1)
    
    echo ""
    log_info "========== 打包结果 =========="
    echo "  应用: $final_app_path ($app_size)"
    echo "  DMG:  $dmg_path ($dmg_size)"
    log_info "=============================="
}

# 仅构建（不打包 DMG）
build_only() {
    # 先更新版本号
    update_build_version
    
    # 再清理构建
    clean_build
    
    # 构建
    build_app
    
    # 复制 .app 到输出目录
    local app_path=$(find "${OUTPUT_DIR}/DerivedData" -name "${PROJECT_NAME}.app" -type d | head -1)
    
    if [ -d "$app_path" ]; then
        local final_app_path="${OUTPUT_DIR}/${PROJECT_NAME}.app"
        cp -R "$app_path" "$final_app_path"
        
        local app_size=$(du -sh "$final_app_path" | cut -f1)
        local app_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${final_app_path}/Contents/Info.plist" 2>/dev/null || echo "unknown")
        
        echo ""
        log_info "========== 构建结果 =========="
        echo "  应用: $final_app_path ($app_size)"
        echo "  版本: $app_version"
        log_info "=============================="
    else
        log_error "找不到编译后的 .app 文件"
        exit 1
    fi
}

# 显示帮助
show_help() {
    echo "用法: $0 [选项]"
    echo ""
    echo "选项:"
    echo "  build     仅构建应用（默认）"
    echo "  dmg       构建并创建 DMG 安装包"
    echo "  clean     仅清理构建目录"
    echo "  help      显示此帮助信息"
    echo ""
    echo "环境变量:"
    echo "  CONFIGURATION  构建配置 (默认: Release)"
    echo ""
    echo "示例:"
    echo "  $0 build              # Release 构建"
    echo "  $0 dmg                # Release 构建并打包 DMG"
    echo "  CONFIGURATION=Debug $0 build  # Debug 构建"
}

# 主函数
main() {
    local action="${1:-build}"
    
    echo ""
    echo "============================================"
    echo "  ${PROJECT_NAME} 打包脚本"
    echo "  配置: ${CONFIGURATION}"
    echo "============================================"
    echo ""
    
    case "$action" in
        build)
            build_only
            ;;
        dmg)
            update_build_version
            clean_build
            build_app
            create_dmg
            ;;
        clean)
            clean_build
            ;;
        help|--help|-h)
            show_help
            ;;
        *)
            log_error "未知选项: $action"
            show_help
            exit 1
            ;;
    esac
}

main "$@"
