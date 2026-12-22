//
//  CodexAccountsMonitor.swift
//  Usage4Claude
//
//  Copyright © 2025 f-is-h. All rights reserved.
//

import Combine
import Foundation

/// 监控「当前账号」以外的 Codex 账号用量
///
/// 当前账号仍由 `DataRefreshManager` 负责（菜单栏图标、通知、三级刷新链、智能模式）。
/// 这里只为主界面的其他账号列表取数：各账号的错误和退避互相独立，也不影响当前账号。
/// token 续期走 `CodexAPIService` 共享的 `OAuthTokenCache`，切换账号瞬间的并发请求
/// 不会重复消耗同一枚 refresh_token。
final class CodexAccountsMonitor: ObservableObject {
    struct Status {
        var data: CodexUsageData?
        var errorMessage: String?
        /// 凭据已失效，需要重新登录
        var needsLogin = false
        fileprivate var lastAttemptAt: Date?
        fileprivate var backoff = UsageFetchBackoffPolicy.State.initial
        /// 进行中的请求；结果返回时对不上说明已被更新的请求取代
        fileprivate var requestID: UUID?
    }

    /// 键为账号 ID
    @Published private(set) var statuses: [UUID: Status] = [:]

    private let settings = UserSettings.shared
    /// 不共用 cookie 存储，避免账号之间串 session-token
    private lazy var apiService = CodexAPIService(usesSharedCookies: false)

    /// 要在主界面列出的其他账号；功能关闭时为空
    static var otherAccounts: [Account] {
        let settings = UserSettings.shared
        guard settings.showAllCodexAccounts else { return [] }
        let currentID = settings.currentCodexAccount?.id
        return settings.codexAccounts.filter { $0.id != currentID }
    }

    func refresh(trigger: CodexAccountRefreshPolicy.Trigger) {
        let accounts = Self.otherAccounts
        let ids = Set(accounts.map(\.id))
        // 已删除或已成为当前账号的，不留旧数据
        if statuses.keys.contains(where: { !ids.contains($0) }) {
            statuses = statuses.filter { ids.contains($0.key) }
        }

        let now = Date()
        for account in accounts {
            var status = statuses[account.id] ?? Status()
            guard CodexAccountRefreshPolicy.shouldFetch(
                trigger: trigger,
                isInFlight: status.requestID != nil,
                needsLogin: status.needsLogin,
                lastAttemptAt: status.lastAttemptAt,
                backoff: status.backoff,
                now: now
            ) else { continue }

            let requestID = UUID()
            status.requestID = requestID
            status.lastAttemptAt = now
            if trigger == .accountChanged { status.backoff = .initial }
            statuses[account.id] = status
            fetch(accountID: account.id, requestID: requestID, allowsRetry: true)
        }
    }

    func reset() {
        if !statuses.isEmpty { statuses = [:] }
    }

    private func fetch(accountID: UUID, requestID: UUID, allowsRetry: Bool) {
        // 每次都重新读取凭据：上一次请求期间 token 可能已轮换
        guard let account = settings.codexAccounts.first(where: { $0.id == accountID }) else {
            statuses[accountID] = nil
            return
        }

        apiService.fetchUsage(credential: account.sessionKey) { [weak self] result in
            guard let self, self.statuses[accountID]?.requestID == requestID else { return }

            if allowsRetry, case .failure(let error) = result {
                switch error {
                case UsageError.unauthorized, UsageError.requestCancelled:
                    // unauthorized：被拒的 access_token 已由服务层清除，重试会换一枚新的。
                    // requestCancelled：与当前账号的请求合并后随它一起被取消，不是真实失败
                    self.fetch(accountID: accountID, requestID: requestID, allowsRetry: false)
                    return
                default:
                    break
                }
            }
            self.finish(accountID: accountID, result: result)
        }
    }

    private func finish(accountID: UUID, result: Result<CodexUsageData, Error>) {
        guard var status = statuses[accountID] else { return }
        status.requestID = nil

        switch result {
        case .success(let data):
            status.data = data
            status.errorMessage = nil
            status.needsLogin = false
            status.backoff = .initial

        case .failure(let error):
            AppLog.warning(.refresh, "Usage refresh failed for a non-current Codex account: \(error.localizedDescription)")
            status.errorMessage = error.localizedDescription
            switch error {
            case UsageError.unauthorized, UsageError.sessionExpired:
                status.needsLogin = true
                status.data = nil
            default:
                status.needsLogin = false
            }
            if let failure = DataRefreshManager.backoffFailure(for: error) {
                status.backoff = UsageFetchBackoffPolicy.recordFailure(
                    state: status.backoff,
                    failure: failure,
                    now: Date(),
                    jitterFraction: Double.random(in: 0...UsageFetchBackoffPolicy.maxJitterFraction)
                )
            }
        }
        statuses[accountID] = status
    }
}
