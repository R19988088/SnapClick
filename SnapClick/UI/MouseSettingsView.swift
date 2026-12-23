import SwiftUI

struct MouseSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var controller = SmoothScrollController.shared
    @ObservedObject private var permissions = PermissionManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: "平滑滚动".localized, icon: "computermouse", color: .green)
            DesignCard {
                row(icon: "list.bullet.rectangle") {
                    Text((settings.smoothScrollEnabled ? "平滑滚动已启用" : "平滑滚动未启用").localized)
                    Spacer()
                    Toggle("平滑滚动".localized, isOn: $settings.smoothScrollEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                CardDivider()
                row(icon: permissionGranted ? "checkmark.shield.fill" : "lock.shield") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text((permissionGranted ? "已获得辅助功能权限" : "需要辅助功能权限").localized)
                        Text(statusText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if !permissionGranted {
                        Button("去授权".localized) { permissions.requestAccessibilityPermission() }
                    } else if controller.status == .failed {
                        Button("重试".localized) { controller.refresh() }
                    }
                }
                CardDivider()
                slider(icon: "arrow.up.and.down", title: "每格滚动距离", value: $settings.smoothScrollDistance,
                       range: 1...100, step: 1, label: "\(Int(settings.smoothScrollDistance)) " + "像素".localized)
                CardDivider()
                slider(icon: "waveform.path", title: "平滑度", value: $settings.smoothScrollDuration,
                       range: 60...500, step: 10, label: "\(Int(settings.smoothScrollDuration)) " + "毫秒".localized)
                CardDivider()
                slider(icon: "speedometer", title: "滚动加速", value: $settings.smoothScrollAcceleration,
                       range: 0...2, step: 0.1, label: String(format: "%.1f", settings.smoothScrollAcceleration))
                CardDivider()
                row(icon: "arrow.up.arrow.down") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("反转滚动方向".localized)
                        Text("触控板、Magic Mouse 及其他连续滚动输入不受影响。".localized)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Toggle("反转滚动方向".localized, isOn: $settings.smoothScrollReversed)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                CardDivider()
                row(icon: "arrow.counterclockwise") {
                    Text("恢复默认设置".localized)
                    Spacer()
                    Button("恢复默认设置".localized) { settings.resetSmoothScrollParameters() }
                }
            }
            .tint(.green)
        }
        .onAppear { controller.refresh() }
    }

    private var permissionGranted: Bool {
        controller.status == .running || (controller.status != .permissionRequired && permissions.hasAccessibilityPermission)
    }

    private var statusText: String {
        switch controller.status {
        case .running: return "SnapClick 已就绪".localized
        case .permissionRequired: return "需要辅助功能权限".localized
        case .failed: return "无法启动平滑滚动".localized
        case .disabled: return "平滑滚动未启用".localized
        }
    }

    private func row<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(.green)
                .frame(width: 30, height: 30)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            content()
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, DT.rowPadH)
        .padding(.vertical, DT.rowPadV)
    }

    private func slider(icon: String, title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double, label: String) -> some View {
        row(icon: icon) {
            Text(title.localized)
                .frame(minWidth: 90, alignment: .leading)
            Spacer(minLength: 8)
            Slider(value: value, in: range, step: step) { Text(title.localized) }
                .labelsHidden()
                .frame(minWidth: 100, maxWidth: 200)
                .accessibilityValue(label)
            Text(label)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
        }
    }
}
