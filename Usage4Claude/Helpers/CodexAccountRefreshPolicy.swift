//
//  CodexAccountRefreshPolicy.swift
//  Usage4Claude
//
//  Pure decision for whether a non-current Codex account should be fetched now.
//  Free of app dependencies so the SwiftPM test target can compile it.
//

import Foundation

/// 「其他 Codex 账号」的刷新时机判定（每个账号独立一份状态）
enum CodexAccountRefreshPolicy {
    enum Trigger: Equatable, Sendable {
        /// 定时器、系统唤醒、重置验证
        case automatic
        /// 手动刷新、打开 Popover
        case userInitiated
        /// 登录、切换账号：凭据可能已更换，旧状态一律作废
        case accountChanged
    }

    /// 自动刷新的最小间隔：重置验证会在几十秒内连发数次，不该让每个账号都跟着连发
    static let automaticMinimumInterval: TimeInterval = 55
    /// 用户操作的最小间隔，与主账号一致
    static let userInitiatedMinimumInterval: TimeInterval = 10

    static func shouldFetch(
        trigger: Trigger,
        isInFlight: Bool,
        needsLogin: Bool,
        lastAttemptAt: Date?,
        backoff: UsageFetchBackoffPolicy.State,
        now: Date
    ) -> Bool {
        if trigger == .accountChanged { return true }
        if isInFlight { return false }

        if trigger == .automatic {
            // 凭据已失效，重试也不会变好，等用户处理
            if needsLogin { return false }
            guard UsageFetchBackoffPolicy.shouldFetch(state: backoff, now: now) else { return false }
        }

        guard let lastAttemptAt else { return true }
        let minimum = trigger == .automatic ? automaticMinimumInterval : userInitiatedMinimumInterval
        return now.timeIntervalSince(lastAttemptAt) >= minimum
    }
}
