//
//  OAuthTokenCache.swift
//  Usage4Claude
//
//  审计报告 4.2：OAuth access_token 的缓存 + 单飞合并，用 actor 替代手写
//  NSLock + 等待者数组。actor 方法天然串行化：并发调用者在 await 挂起点让出
//  执行权，后到者发现 refreshTask 已存在就直接复用同一个 Task，无需手动维护
//  等待者列表或操心「忘记唤醒某个等待者」这类问题。
//  Copyright © 2025 f-is-h. All rights reserved.
//

import Foundation

/// 单个 Provider 的 OAuth access_token 缓存 + 单飞刷新
///
/// 按凭据（refresh_token）分别缓存：同时监控多个账号时，各账号的 token 互不挤掉对方，
/// 单飞也按凭据各自合并。
actor OAuthTokenCache {
    /// 一次刷新换到的结果（不同 Provider 的响应结构不同，调用方在 refresh 闭包里统一成这个形状）
    struct Tokens {
        let accessToken: String
        /// 刷新端点可能不轮换 refresh_token（返回空字符串时应视为沿用旧值，由调用方在闭包里处理好）
        let refreshToken: String
        let expiresAt: Date
    }

    /// 键为凭据（refresh_token）
    private var entries: [String: Tokens] = [:]
    /// 进行中的刷新，键为发起刷新时的凭据
    private var refreshTasks: [String: Task<Tokens, Error>] = [:]
    private var cacheRevision = 0

    /// Seed the cache with credentials issued by an interactive login.
    /// Older in-flight refreshes must not overwrite this new login.
    func store(_ tokens: Tokens) {
        cacheRevision += 1
        entries[tokens.refreshToken] = tokens
    }

    /// 获取有效的 access_token：命中缓存直接返回；否则发起刷新，
    /// 同一 refresh_token 的并发调用自动复用同一次网络请求的结果。
    /// - Parameters:
    ///   - refreshToken: 当前 refresh_token
    ///   - margin: 提前刷新余量，避免用到临期 token（默认 5 分钟）
    ///   - refresh: 实际发起网络刷新的闭包，返回新的 token 三元组
    func accessToken(
        refreshToken: String,
        margin: TimeInterval = 5 * 60,
        refresh: @escaping (String) async throws -> Tokens
    ) async throws -> String {
        if let cached = validCachedToken(refreshToken: refreshToken, margin: margin) {
            return cached
        }

        // 同一 refresh_token 已有刷新在进行中：直接复用同一个 Task 的结果
        if let task = refreshTasks[refreshToken] {
            return try await task.value.accessToken
        }

        let revision = cacheRevision
        let task = Task<Tokens, Error> {
            try await refresh(refreshToken)
        }
        refreshTasks[refreshToken] = task

        defer {
            // 避免把已完成（成功或失败）的旧 Task 留在原地，导致下次误判为"仍在进行中"
            refreshTasks[refreshToken] = nil
        }

        let tokens = try await task.value
        if revision == cacheRevision {
            // 凭据轮换后旧键不会再被用到
            entries[refreshToken] = nil
            entries[tokens.refreshToken] = tokens
        }
        return tokens.accessToken
    }

    /// 返回尚未过期的缓存 token（不触发刷新）
    /// 供刷新失败（网络瞬断/服务端抖动）时回退使用：默认 margin 0——
    /// 哪怕 token 已进入提前刷新窗口，只要还没真正过期就可以顶用一轮。
    func validCachedToken(refreshToken: String, margin: TimeInterval = 0) -> String? {
        guard let cached = entries[refreshToken], !cached.accessToken.isEmpty,
              cached.expiresAt > Date().addingTimeInterval(margin) else { return nil }
        return cached.accessToken
    }

    /// Credential-free timing metadata, including expired tokens for diagnostics.
    func tokenTiming(refreshToken: String) -> (expiresAt: Date, isEstimated: Bool)? {
        guard let cached = entries[refreshToken], !cached.accessToken.isEmpty else { return nil }
        let issuedExpiry = jwtExpiry(from: cached.accessToken)
        return (issuedExpiry ?? cached.expiresAt, issuedExpiry == nil)
    }

    func credential(forAccessToken accessToken: String) -> String? {
        entries.first { $0.value.accessToken == accessToken }?.key
    }

    /// 只作废一枚被服务端拒绝的 access_token，其他账号的缓存不受影响
    func invalidate(accessToken: String) {
        guard let credential = credential(forAccessToken: accessToken) else { return }
        entries[credential] = nil
    }

    /// 清除全部缓存，强制下次重新走网络刷新
    func clear() {
        cacheRevision += 1
        entries.removeAll()
    }
}
