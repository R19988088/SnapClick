import SwiftUI

struct KeyboardSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "键盘功能".localized, icon: "keyboard", color: DT.accent)
                DesignCard {
                    VStack(alignment: .leading, spacing: 0) {
                        ToggleRow(
                            title: "将 F1、F2 等键用作标准功能键".localized,
                            description: "仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。".localized,
                            isOn: $settings.externalFunctionKeysUseStandard
                        )
                        if !settings.externalFunctionKeysUseStandard {
                            CardDivider()
                            Text("关闭后，直接按 F1-F6 控制亮度与桌面，F7-F9 控制播放，F10-F12 控制音量。".localized)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, DT.rowPadH)
                                .padding(.vertical, DT.rowPadV)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Finder 键盘操作".localized, icon: "folder", color: .blue)
                DesignCard {
                    ToggleRow(
                        title: "Del 删除到废纸篓".localized,
                        description: "Finder 中按 Del 将选中文件移到废纸篓".localized,
                        isOn: $settings.finderDeleteToTrashEnabled
                    )
                }
            }
        }
    }
}
