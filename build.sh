#!/bin/bash
# =============================================================================
# Lyrics App 打包脚本
# 功能：构建 Release 版本 + 创建 DMG 安装包
# 用法：./build.sh [选项]
#   build     仅构建应用（默认）
#   dmg       构建并创建 DMG 安装包
#   clean     仅清理构建目录
# =============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_NAME="Lyrics"
PROJECT_PATH="${SCRIPT_DIR}/Lyrics.xcodeproj"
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

# 生成时间戳构建号 (格式: YYYYMMDDHHMMSS)
TIMESTAMP_BUILD=$(date +"%Y%m%d%H%M%S")
CURRENT_YEAR=$(date +"%Y")

# 自动生成版本号时间戳并更新相关文件
update_build_version() {
    # 生成时间戳格式: YYYYMMDDHHMMSS
    local build_number="${TIMESTAMP_BUILD}"
    local marketing_version=$(get_marketing_version)
    local info_plist="${SCRIPT_DIR}/Lyrics/Info.plist"
    
    log_info "更新构建版本号: ${build_number}"
    
    # 更新 project.pbxproj 中的 CURRENT_PROJECT_VERSION
    sed -i '' "s/CURRENT_PROJECT_VERSION = .*/CURRENT_PROJECT_VERSION = ${build_number};/" "${PROJECT_PATH}/project.pbxproj"
    log_success "已更新 project.pbxproj: CURRENT_PROJECT_VERSION = ${build_number}"
    
    # 更新 project.pbxproj 中的 INFOPLIST_KEY_NSHumanReadableCopyright
    local copyright_text="Copyright © ${CURRENT_YEAR} JasonJe. All rights reserved."
    sed -i '' "s/INFOPLIST_KEY_NSHumanReadableCopyright = \"[^\"]*\"/INFOPLIST_KEY_NSHumanReadableCopyright = \"${copyright_text}\"/g" "${PROJECT_PATH}/project.pbxproj"
    log_success "已更新 project.pbxproj: INFOPLIST_KEY_NSHumanReadableCopyright"
    
    # 使用 PlistBuddy 更新 Info.plist 中的 CFBundleVersion (构建号)
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${build_number}" "${info_plist}" 2>/dev/null || {
        log_warning "无法更新 Info.plist CFBundleVersion，尝试添加新键"
        /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string ${build_number}" "${info_plist}"
    }
    
    # 更新 Info.plist 中的 CFBundleShortVersionString (版本号)
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${marketing_version}" "${info_plist}" 2>/dev/null || {
        log_warning "无法更新 Info.plist CFBundleShortVersionString，尝试添加新键"
        /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string ${marketing_version}" "${info_plist}"
    }
    
    # 更新 Copyright 信息
    local copyright_text="Copyright © ${CURRENT_YEAR} JasonJe. All rights reserved."
    /usr/libexec/PlistBuddy -c "Set :NSHumanReadableCopyright ${copyright_text}" "${info_plist}" 2>/dev/null || {
        log_warning "无法更新 Info.plist NSHumanReadableCopyright，尝试添加新键"
        /usr/libexec/PlistBuddy -c "Add :NSHumanReadableCopyright string ${copyright_text}" "${info_plist}"
    }
    
    # Touch 文件确保 Xcode 知道文件已更改
    touch "${info_plist}"
    
    log_success "版本号已更新: ${marketing_version} (${build_number})"
}

# 获取版本号（从 project.pbxproj 读取）
get_marketing_version() {
    local version=$(grep -m1 "MARKETING_VERSION" "${PROJECT_PATH}/project.pbxproj" | sed 's/.*= \(.*\);/\1/' | tr -d ' ')
    echo "${version:-1.0}"
}

# 清理旧的构建文件
clean_build() {
    log_info "清理构建目录..."
    rm -rf "${OUTPUT_DIR}"
    rm -rf "${PROJECT_PATH}/xcuserdata"
    rm -rf "${SCRIPT_DIR}/DerivedData"
    xcodebuild clean -project "${PROJECT_PATH}" -scheme "${SCHEME}" -configuration "${CONFIGURATION}" 2>/dev/null || true
    log_success "清理完成"
}

# 编译构建
build_app() {
    log_info "开始构建 ${PROJECT_NAME} (${CONFIGURATION})..."
    
    # 获取版本号
    local marketing_version=$(get_marketing_version)
    local build_version="${TIMESTAMP_BUILD}"
    local copyright_text="Copyright © ${CURRENT_YEAR} JasonJe. All rights reserved."
    
    log_info "版本号: ${marketing_version} (${build_version})"
    log_info "版权信息: ${copyright_text}"
    
    # 构建，传递版本号和版权信息
    xcodebuild \
        -project "${PROJECT_PATH}" \
        -scheme "${SCHEME}" \
        -configuration "${CONFIGURATION}" \
        -derivedDataPath "${OUTPUT_DIR}/DerivedData" \
        CURRENT_PROJECT_VERSION="${build_version}" \
        MARKETING_VERSION="${marketing_version}" \
        INFOPLIST_KEY_NSHumanReadableCopyright="${copyright_text}" \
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
    
    # 获取版本号
    local marketing_version=$(get_marketing_version)
    
    # 创建 DMG（使用版本号命名）
    local dmg_name="${PROJECT_NAME}-${marketing_version}.dmg"
    local dmg_path="${OUTPUT_DIR}/${dmg_name}"
    
    log_info "创建 DMG 安装包..."
    
    # 临时 DMG 路径
    local tmp_dmg="/tmp/${PROJECT_NAME}_tmp.dmg"
    local volume_name="${PROJECT_NAME}"
    local volume_mount="/Volumes/${volume_name}"
    
    # 清理可能存在的旧挂载
    hdiutil detach "${volume_mount}" 2>/dev/null || true
    rm -f "${tmp_dmg}"
    
    # 创建临时文件夹
    local tmp_folder="/tmp/${PROJECT_NAME}_dmg"
    rm -rf "${tmp_folder}"
    mkdir -p "${tmp_folder}"
    
    # 复制 app 到临时文件夹
    cp -R "${app_path}" "${tmp_folder}/"
    
    # 创建 Applications 快捷方式（用于拖拽安装）
    ln -s /Applications "${tmp_folder}/Applications"
    
    # 创建 DMG
    hdiutil create -volname "${volume_name}" \
        -srcfolder "${tmp_folder}" \
        -ov -format UDZO \
        -imagekey zlib-level=9 \
        "${dmg_path}"
    
    # 清理临时文件
    rm -rf "${tmp_folder}"
    rm -f "${tmp_dmg}"
    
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
    # 获取版本信息
    local marketing_version=$(get_marketing_version)
    local build_version="${TIMESTAMP_BUILD}"
    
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
        
        echo ""
        log_info "========== 构建结果 =========="
        echo "  应用: $final_app_path ($app_size)"
        echo "  版本: ${marketing_version} (${build_version})"
        echo "  Copyright: © ${CURRENT_YEAR} JasonJe"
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
    
    # 获取版本信息
    local marketing_version=$(get_marketing_version)
    local build_version="${TIMESTAMP_BUILD}"
    
    echo ""
    echo "============================================"
    echo "  ${PROJECT_NAME} 打包脚本"
    echo "============================================"
    echo "  版本号:   ${marketing_version}"
    echo "  构建号:   ${build_version}"
    echo "  配置:     ${CONFIGURATION}"
    echo "  Copyright: © ${CURRENT_YEAR} JasonJe"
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
