//
//  CodexOtherAccountsView.swift
//  Usage4Claude
//
//  Copyright © 2025 f-is-h. All rights reserved.
//

import SwiftUI

/// 主界面底部的「其他 Codex 账号」列表：每个账号一格，点击切换为当前账号
struct CodexOtherAccountsView: View {
    let accounts: [Account]
    let statuses: [UUID: CodexAccountsMonitor.Status]
    let showRemainingMode: Bool
    let width: CGFloat

    private static let rowHeight: CGFloat = 50
    private static let spacing: CGFloat = 6
    /// 超过这个行数改为滚动，避免弹窗高过屏幕
    private static let maxVisibleRows = 4

    /// 双 Provider 时弹窗较宽，分两栏
    private var columnCount: Int { width > 400 ? 2 : 1 }

    private var rowCount: Int { (accounts.count + columnCount - 1) / columnCount }

    private var listHeight: CGFloat {
        let rows = CGFloat(min(rowCount, Self.maxVisibleRows))
        return rows * Self.rowHeight + max(0, rows - 1) * Self.spacing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            Text(L.Usage.codexOtherAccounts)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundColor(.secondary)

            if rowCount > Self.maxVisibleRows {
                ScrollView { grid }
                    .frame(height: listHeight)
            } else {
                grid
                    .frame(height: listHeight)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(width: width)
    }

    private var grid: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columnCount),
            spacing: Self.spacing
        ) {
            ForEach(accounts) { account in
                CodexOtherAccountRow(
                    account: account,
                    status: statuses[account.id],
                    showRemainingMode: showRemainingMode
                )
                .frame(height: Self.rowHeight)
            }
        }
    }
}

private struct CodexOtherAccountRow: View {
    let account: Account
    let status: CodexAccountsMonitor.Status?
    let showRemainingMode: Bool

    var body: some View {
        Button(action: { UserSettings.shared.switchToCodexAccount(account) }) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text(account.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    // 有缓存数据时的瞬时错误：保留数据，只加标记
                    if status?.data != nil, let error = status?.errorMessage {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                            .foregroundColor(.orange)
                            .accessibilityLabel(error)
                    }
                    Spacer(minLength: 0)
                }
                detail
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    @ViewBuilder
    private var detail: some View {
        if let data = status?.data {
            HStack(spacing: 12) {
                if let primary = data.primary {
                    metric(
                        L.Usage.fiveHourLimitShort,
                        limit: primary,
                        color: UsageColorScheme.codexPrimaryColorSwiftUI(primary.percentage)
                    )
                }
                if let secondary = data.secondary {
                    metric(
                        L.Usage.sevenDayLimitShort,
                        limit: secondary,
                        color: UsageColorScheme.codexSecondaryColorSwiftUI(secondary.percentage)
                    )
                }
                if data.primary == nil && data.secondary == nil {
                    message("-")
                }
            }
        } else if status?.needsLogin == true {
            message(L.Usage.codexRelogin, color: .orange)
        } else if let error = status?.errorMessage {
            message(error, color: .orange)
        } else {
            message(L.Usage.loading)
        }
    }

    private func message(_ text: String, color: Color = .secondary) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundColor(color)
            .lineLimit(1)
    }

    /// 距重置的时间，如 "2h30m"、"3d4h"。格子很窄，放不下本地化的「還剩 2小時30分鐘」，
    /// 所以和 "5h" / "7d" 标签一样用各语言通用的缩写
    private static func countdown(to resetsAt: Date?) -> String {
        guard let resetsAt else { return "-" }
        let minutes = max(0, Int((resetsAt.timeIntervalSinceNow / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 24 * 60 { return "\(minutes / 60)h\(minutes % 60)m" }
        let hours = minutes / 60
        return "\(hours / 24)d\(hours % 24)h"
    }

    private func metric(_ label: String, limit: CodexUsageData.LimitData, color: Color) -> some View {
        let displayed = UsageDisplayMode.displayedPercentage(
            usedPercentage: limit.percentage,
            showRemainingMode: showRemainingMode
        )
        let fill = UsageDisplayMode.fillRange(
            usedPercentage: limit.percentage,
            showRemainingMode: showRemainingMode
        )
        return VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(label)
                    .foregroundColor(.secondary)
                Text("\(Int(displayed))%")
                    .fontWeight(.semibold)
                    .foregroundColor(color)
                Spacer(minLength: 0)
                Text(Self.countdown(to: limit.resetsAt))
                    .foregroundColor(.secondary)
            }
            .font(.system(size: 10))
            .lineLimit(1)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.2))
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * fill.length)
                        .offset(x: proxy.size.width * fill.from)
                }
            }
            .frame(height: 3)
        }
        .frame(maxWidth: .infinity)
    }
}
