//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftUI

/// 并排对比中单个模型的输出列。
struct CompareColumn: Identifiable {
    let presetID: UUID
    var presetName: String
    var modelName: String
    var text: String = ""
    var usage: TokenUsage = .zero
    var status: CompareStatus = .idle
    var errorMessage: String?

    var id: UUID { presetID }

    enum CompareStatus: String {
        case idle
        case streaming
        case done
        case failed
        case cancelled
    }
}

/// 多模型并排对比视图模型：同一 prompt 并发发给多个已配置预设，逐列累积输出。
/// 每列使用独立的 ChatService 实例，互不干扰「停止生成」。
@MainActor
final class CompareViewModel: ObservableObject {
    @Published var columns: [CompareColumn] = []
    @Published var isRunning = false
    @Published var promptText = ""

    private let appState: AppState
    private var services: [UUID: ChatService] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]

    init(appState: AppState) {
        self.appState = appState
    }

    /// 全部可用预设（有有效密钥的排前面仅为展示，选择时自行判断）。
    var presets: [ModelPreset] { appState.presets }

    /// 是否已选中某预设。
    func isSelected(_ id: UUID) -> Bool {
        columns.contains { $0.presetID == id }
    }

    /// 切换预设的选中状态；运行中不可更改。
    func toggle(_ preset: ModelPreset) {
        guard !isRunning else { return }
        if let index = columns.firstIndex(where: { $0.presetID == preset.id }) {
            columns.remove(at: index)
        } else {
            columns.append(CompareColumn(
                presetID: preset.id,
                presetName: preset.name,
                modelName: preset.modelName
            ))
        }
    }

    /// 发起并发对比请求。
    func start() {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !columns.isEmpty, !isRunning else { return }
        isRunning = true

        let message = ChatMessage(role: .user, content: trimmed)
        let systemPrompt = appState.systemPrompt

        for index in columns.indices {
            columns[index].text = ""
            columns[index].usage = .zero
            columns[index].status = .streaming
            columns[index].errorMessage = nil
        }

        // 快照列信息，避免遍历时因数组变化出错。
        let snapshot = columns.map { (id: $0.presetID, name: $0.presetName, model: $0.modelName) }

        for item in snapshot {
            guard let preset = appState.presets.first(where: { $0.id == item.id }) else {
                setStatus(.failed, for: item.id, error: "预设已不存在")
                continue
            }
            let apiKey = preset.keychainKey.flatMap { KeychainStore.load(forKey: $0) } ?? ""
            guard !apiKey.isEmpty else {
                setStatus(.failed, for: item.id, error: "未配置有效密钥")
                continue
            }

            let service = ChatService()
            services[item.id] = service
            let task = Task { [weak self] in
                // 对比模式不启用工具，避免远程调度副作用；只收集文本与用量。
                let stream = service.stream(
                    preset: preset,
                    messages: [message],
                    systemPrompt: systemPrompt,
                    apiKey: apiKey,
                    tools: []
                )
                do {
                    for try await chunk in stream {
                        try Task.checkCancellation()
                        switch chunk {
                        case .text(let delta):
                            self?.append(delta, for: item.id)
                        case .usage(let usage):
                            self?.addUsage(usage, for: item.id)
                        case .toolCalls:
                            break
                        }
                    }
                    self?.setStatus(.done, for: item.id)
                } catch is CancellationError {
                    self?.setStatus(.cancelled, for: item.id)
                } catch APIError.cancelled {
                    // 用户点「停止」时 service.cancel() 抛出的取消错误：
                    // stop() 已统一标记 cancelled，这里不再覆盖为 failed。
                    self?.setStatus(.cancelled, for: item.id)
                } catch {
                    self?.setStatus(.failed, for: item.id, error: error.localizedDescription)
                }
            }
            tasks[item.id] = task
        }
    }

    /// 停止全部并发请求，保留已生成的部分输出。
    func stop() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        for service in services.values { service.cancel() }
        services.removeAll()
        for index in columns.indices where columns[index].status == .streaming {
            columns[index].status = .cancelled
        }
        isRunning = false
    }

    func cleanup() {
        stop()
    }

    // MARK: - 线程安全的列更新（均在 MainActor）

    private func append(_ delta: String, for id: UUID) {
        guard let index = columns.firstIndex(where: { $0.presetID == id }) else { return }
        columns[index].text += delta
    }

    private func addUsage(_ usage: TokenUsage, for id: UUID) {
        guard let index = columns.firstIndex(where: { $0.presetID == id }) else { return }
        columns[index].usage = columns[index].usage + usage
    }

    private func setStatus(_ status: CompareColumn.CompareStatus, for id: UUID, error: String? = nil) {
        guard let index = columns.firstIndex(where: { $0.presetID == id }) else { return }
        columns[index].status = status
        columns[index].errorMessage = error
        if status == .done || status == .failed || status == .cancelled {
            // 全部列结束后关闭运行态。
            if columns.allSatisfy({ $0.status == .done || $0.status == .failed || $0.status == .cancelled }) {
                isRunning = false
            }
        }
    }
}
