//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 全局用量统计：累计输入/输出 token、请求次数、按当前模型估算的累计费用。
struct UsageStatsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showResetConfirm = false

    private var modelName: String { appState.activePreset?.modelName ?? "" }

    private var totalCost: Double? {
        CostEstimator.costUSD(
            usage: TokenUsage(
                promptTokens: appState.usageLedger.promptTokens,
                completionTokens: appState.usageLedger.completionTokens
            ),
            modelName: modelName,
            customRules: appState.priceRules,
            catalogRules: appState.catalogRules
        )
    }

    var body: some View {
        List {
            Section {
                statRow("输入 token", value: "\(appState.usageLedger.promptTokens)")
                statRow("输出 token", value: "\(appState.usageLedger.completionTokens)")
                statRow("合计 token", value: "\(appState.usageLedger.totalTokens)")
                statRow("请求次数", value: "\(appState.usageLedger.requestCount)")
            } header: {
                Text("累计用量")
            }

            Section {
                statRow("当前模型", value: modelName.isEmpty ? "—" : modelName)
                statRow("估算费用", value: totalCost.map { CostEstimator.formatUSD($0) } ?? "未配置单价")
            } header: {
                Text("费用估算")
            } footer: {
                Text("按当前选中模型的单价估算全部累计用量，跨模型使用时仅作粗略参考。计价规则可在上一页自定义。")
            }

            Section {
                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    Label("重置用量统计", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .navigationTitle("用量与费用")
        .navigationBarTitleDisplayMode(.inline)
        .alert("重置用量统计", isPresented: $showResetConfirm) {
            Button("取消", role: .cancel) { }
            Button("重置", role: .destructive) { appState.resetUsageLedger() }
        } message: {
            Text("将清空累计 token 与请求次数。此操作不影响会话内容。")
        }
    }

    private func statRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// 计价规则管理：自定义单价覆盖内置参考价。
struct PriceRulesView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editing: PriceRule?
    @State private var showEditor = false

    var body: some View {
        List {
            Section {
                ForEach(appState.priceRules) { rule in
                    Button {
                        editing = rule
                        showEditor = true
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.modelPattern)
                                .foregroundStyle(.primary)
                            Text("入 \(CostEstimator.formatUSD(rule.inputPerMillion))/M · 出 \(CostEstimator.formatUSD(rule.outputPerMillion))/M")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { appState.priceRules[$0].id }
                    appState.priceRules.removeAll { ids.contains($0.id) }
                }
            } header: {
                Text("自定义规则")
            } footer: {
                Text("modelPattern 对模型名做「包含」匹配。命中优先级：自定义 > 每日价格目录 > 内置参考价；同组内取最具体的一条。单价单位为美元/百万 token。")
            }

            Section {
                NavigationLink {
                    PriceCatalogView()
                } label: {
                    Label("每日价格目录", systemImage: "cloud.arrow.down")
                }
                NavigationLink {
                    BuiltInPricesView()
                } label: {
                    Label("查看内置参考价", systemImage: "list.bullet")
                }
            } header: {
                Text("价格来源")
            }
        }
        .navigationTitle("计价规则")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = PriceRule(modelPattern: "", inputPerMillion: 0, outputPerMillion: 0)
                    showEditor = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新增计价规则")
            }
        }
        .sheet(isPresented: $showEditor) {
            if let rule = editing {
                NavigationStack {
                    PriceRuleEditorView(rule: rule) { saved in
                        if let index = appState.priceRules.firstIndex(where: { $0.id == saved.id }) {
                            appState.priceRules[index] = saved
                        } else {
                            appState.priceRules.append(saved)
                        }
                    }
                }
            }
        }
    }
}

/// 每日价格目录：来源、同步状态、自动刷新开关、手动刷新与规则浏览。
struct PriceCatalogView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        List {
            Section {
                LabeledContent("状态", value: appState.catalogSummary)
                LabeledContent("规则数", value: "\(appState.catalogRules.count)")
                Toggle("自动更新（每天）", isOn: $appState.autoUpdatePrices)
            } header: {
                Text("目录状态")
            } footer: {
                Text("ISH 每天从开源仓库拉取各大厂商模型的最新价格。开启自动更新后，启动与回到前台时按 24 小时间隔检查；也可手动刷新。网络不可用时自动沿用上次缓存。")
            }

            Section {
                Button {
                    Task { await appState.refreshPricesIfNeeded(force: true) }
                } label: {
                    HStack {
                        Label("立即刷新价格", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if appState.isRefreshingPrices {
                            ProgressView()
                        }
                    }
                }
                .disabled(appState.isRefreshingPrices)
            }

            Section {
                if appState.catalogRules.isEmpty {
                    Text("暂无目录数据，请刷新或检查网络。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.catalogRules) { rule in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.modelPattern)
                            Text("入 \(CostEstimator.formatUSD(rule.inputPerMillion))/M · 出 \(CostEstimator.formatUSD(rule.outputPerMillion))/M")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("目录内模型（\(appState.catalogRules.count)）")
            }
        }
        .navigationTitle("价格目录")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 内置参考价只读列表。
private struct BuiltInPricesView: View {
    var body: some View {
        List {
            ForEach(CostEstimator.builtInRules) { rule in
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.modelPattern)
                    Text("入 \(CostEstimator.formatUSD(rule.inputPerMillion))/M · 出 \(CostEstimator.formatUSD(rule.outputPerMillion))/M")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("内置参考价")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 计价规则编辑表单。
private struct PriceRuleEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PriceRule
    let onSave: (PriceRule) -> Void

    init(rule: PriceRule, onSave: @escaping (PriceRule) -> Void) {
        _draft = State(initialValue: rule)
        self.onSave = onSave
    }

    private var isValid: Bool {
        !draft.modelPattern.trimmingCharacters(in: .whitespaces).isEmpty
            && draft.inputPerMillion >= 0
            && draft.outputPerMillion >= 0
    }

    var body: some View {
        Form {
            Section {
                TextField("模型名关键字", text: $draft.modelPattern)
                    .textInputAutocapitalization(.never)
                TextField("输入单价（美元/百万 token）", value: $draft.inputPerMillion, format: .number)
                    .keyboardType(.decimalPad)
                TextField("输出单价（美元/百万 token）", value: $draft.outputPerMillion, format: .number)
                    .keyboardType(.decimalPad)
            } header: {
                Text("规则")
            } footer: {
                Text("例如填 gpt-4o 可匹配所有含该字样的模型名。价格仅供参考。")
            }
        }
        .navigationTitle("计价规则")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    onSave(draft)
                    dismiss()
                }
                .disabled(!isValid)
            }
        }
    }
}

#Preview {
    NavigationStack {
        UsageStatsView()
            .environmentObject(AppState())
    }
}
