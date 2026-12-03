//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 主题偏好。使用 String rawValue 便于持久化。
enum ThemePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// UI 风格偏好。首次启动时让用户二选一，之后可在设置里更改。
/// - classic：系统原生列表/工具栏风格。
/// - liquidGlass：液态玻璃观感（材质 + 高光描边 + 阴影），iOS 16+ 兼容实现。
enum UIStylePreference: String, CaseIterable, Identifiable {
    case classic
    case liquidGlass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "经典 UI"
        case .liquidGlass: return "液态玻璃"
        }
    }

    var subtitle: String {
        switch self {
        case .classic: return "熟悉的系统原生外观"
        case .liquidGlass: return "通透、灵动的玻璃质感"
        }
    }

    var icon: String {
        switch self {
        case .classic: return "square.stack.3d.up.fill"
        case .liquidGlass: return "sparkles"
        }
    }
}

/// 应用级共享状态。
/// 数据源统一走 SessionStoring（iOS 17+ SwiftData / iOS 16 JSON 文件），
/// 密钥仍存 Keychain，不进入 Store。
@MainActor
final class AppState: ObservableObject {
    @Published var theme: ThemePreference {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey) }
    }

    /// UI 风格（经典 / 液态玻璃）。didSet 同时标记「已选择」，避免首启引导重复出现。
    @Published var uiStyle: UIStylePreference {
        didSet {
            UserDefaults.standard.set(uiStyle.rawValue, forKey: Self.uiStyleKey)
            UserDefaults.standard.set(true, forKey: Self.uiStyleChosenKey)
        }
    }

    /// 用户是否已在首次启动选择过 UI 风格。
    @Published var hasChosenUIStyle: Bool {
        didSet { UserDefaults.standard.set(hasChosenUIStyle, forKey: Self.uiStyleChosenKey) }
    }

    @Published var sessions: [ChatSession] = []
    @Published var presets: [ModelPreset] = []
    @Published var tools: [ToolDefinition] = []
    @Published var promptTemplates: [PromptTemplate] = []
    @Published var systemPrompt: String = ""
    @Published var selectedPresetID: UUID?
    @Published var loadError: String?

    /// 已安装插件（UserDefaults JSON 持久化）。贡献在读取时动态合并，不物化进 tools。
    @Published var installedPlugins: [InstalledPlugin] {
        didSet { Self.saveJSON(installedPlugins, key: Self.pluginsKey) }
    }

    /// 插件合并后的实际工具集（对话页与工具页统一读这个）。
    var effectiveTools: [ToolDefinition] {
        PluginService.mergeTools(userTools: tools, plugins: installedPlugins)
    }

    /// 插件合并后的快捷指令集。
    var effectiveCommands: [PromptTemplate] {
        PluginService.mergeCommands(userTemplates: promptTemplates, plugins: installedPlugins)
    }

    /// 插件合并后的系统提示词（全局作用域，供非会话场景使用）。
    var effectiveSystemPrompt: String {
        PluginService.composeSystemPrompt(base: systemPrompt, plugins: installedPlugins)
    }

    // MARK: - 在线插件索引
    /// 从仓库 raw 同步的在线插件条目（条目内嵌完整 manifest，缓存优先）。
    @Published var pluginIndex: [PluginIndexEntry] = []
    /// 索引来源与生成时间的可读描述。
    @Published var pluginIndexSummary: String = "尚未同步"
    /// 正在拉取插件索引。
    @Published var isRefreshingPluginIndex = false

    // MARK: - 会话级插件作用域
    /// 会话 id(uuidString) → 该会话内禁用的插件 manifest.id 集合。
    /// 用独立 UserDefaults 映射，不改 ChatSession 结构（零 schema 风险）；
    /// 空集/缺省表示该会话允许全部已启用插件。
    @Published var sessionDisabledPlugins: [String: [String]] {
        didSet { Self.saveJSON(sessionDisabledPlugins, key: Self.sessionPluginsKey) }
    }

    /// 某会话当前生效的插件（全局已启用 + 该会话未禁用）。
    func pluginsActive(in sessionID: UUID) -> [InstalledPlugin] {
        let disabled = Set(sessionDisabledPlugins[sessionID.uuidString] ?? [])
        return installedPlugins.filter { $0.isEnabled && !disabled.contains($0.manifest.id) }
    }

    /// 某会话合并后的工具集。
    func effectiveTools(in sessionID: UUID) -> [ToolDefinition] {
        PluginService.mergeTools(userTools: tools, plugins: pluginsActive(in: sessionID))
    }

    /// 某会话合并后的快捷指令集。
    func effectiveCommands(in sessionID: UUID) -> [PromptTemplate] {
        PluginService.mergeCommands(userTemplates: promptTemplates, plugins: pluginsActive(in: sessionID))
    }

    /// 某会话合并后的系统提示词。
    func effectiveSystemPrompt(in sessionID: UUID) -> String {
        PluginService.composeSystemPrompt(base: systemPrompt, plugins: pluginsActive(in: sessionID))
    }

    /// 切换某会话内某插件的启用状态（会话级作用域）。
    func setPlugin(_ manifestID: String, enabledIn sessionID: UUID, enabled: Bool) {
        let key = sessionID.uuidString
        var disabled = Set(sessionDisabledPlugins[key] ?? [])
        if enabled { disabled.remove(manifestID) } else { disabled.insert(manifestID) }
        if disabled.isEmpty {
            sessionDisabledPlugins.removeValue(forKey: key)
        } else {
            sessionDisabledPlugins[key] = disabled.sorted()
        }
    }

    /// 某会话内该插件是否生效。
    func isPlugin(_ manifestID: String, enabledIn sessionID: UUID) -> Bool {
        !(sessionDisabledPlugins[sessionID.uuidString] ?? []).contains(manifestID)
    }

    /// 上下文裁剪策略（UserDefaults 持久化）。
    @Published var contextPolicy: ContextPolicy {
        didSet { UserDefaults.standard.set(contextPolicy.rawValue, forKey: Self.contextPolicyKey) }
    }
    /// 全局 token 用量账本（UserDefaults 持久化，轻量单值）。
    @Published var usageLedger: UsageLedger {
        didSet { Self.saveJSON(usageLedger, key: Self.ledgerKey) }
    }
    /// 用户自定义计价规则；命中优先级最高。
    @Published var priceRules: [PriceRule] {
        didSet { Self.saveJSON(priceRules, key: Self.priceRulesKey) }
    }

    // MARK: - 每日价格目录

    /// 从仓库 raw 文件同步的目录规则（命中优先级介于自定义与内置之间）。
    @Published var catalogRules: [PriceRule] = []
    /// 是否自动更新价格目录（启动时 + 定时）。
    @Published var autoUpdatePrices: Bool {
        didSet { UserDefaults.standard.set(autoUpdatePrices, forKey: Self.autoUpdatePricesKey) }
    }
    /// 目录来源与生成时间的可读描述，供设置页展示。
    @Published var catalogSummary: String = "尚未同步"
    /// 正在拉取目录（UI 展示进度）。
    @Published var isRefreshingPrices = false

    // MARK: - 外部意图（URL Scheme / Share Extension）
    /// 待填入输入框的草稿文本；ChatView 出现时消费并清空。
    @Published var pendingDraft: String?
    /// 需要导航到的会话 id；会话列表监听后跳转。
    @Published var navigateToSessionID: UUID?
    /// 待用户确认的分享内容（新建会话草稿）。
    @Published var incomingShare: SharedPayload?
    /// 待用户确认安装的插件（URL Scheme 触发）。
    @Published var pendingPluginInstall: PluginInstallRequest?
    /// 插件安装结果提示（成功/失败文案），UI 层弹出后清空。
    @Published var pluginInstallMessage: String?

    /// iCloud 同步开关（本地优先，默认关）；不可用时强制关。
    @Published var iCloudSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(iCloudSyncEnabled, forKey: Self.iCloudSyncKey) }
    }

    /// 启动时展示启动视图的秒数；0 表示跳过。
    let launchDuration: Double = 0.8

    private let store: SessionStoring
    private static let themeKey = "ish.theme.preference"
    private static let uiStyleKey = "ish.ui.style"
    private static let uiStyleChosenKey = "ish.ui.style.chosen"
    private static let seededKey = "ish.data.seeded.v1"
    private static let contextPolicyKey = "ish.context.policy"
    private static let ledgerKey = "ish.usage.ledger"
    private static let priceRulesKey = "ish.price.rules"
    private static let autoUpdatePricesKey = "ish.price.autoUpdate"
    private static let iCloudSyncKey = "ish.icloud.enabled"
    private static let pluginsKey = "ish.plugins.installed"
    private static let sessionPluginsKey = "ish.plugins.sessionScope"

    init(store: SessionStoring? = nil) {
        self.store = store ?? StoreFactory.makeStore()
        let raw = UserDefaults.standard.string(forKey: Self.themeKey) ?? ""
        self.theme = ThemePreference(rawValue: raw) ?? .system
        let styleRaw = UserDefaults.standard.string(forKey: Self.uiStyleKey) ?? ""
        self.uiStyle = UIStylePreference(rawValue: styleRaw) ?? .classic
        self.hasChosenUIStyle = UserDefaults.standard.bool(forKey: Self.uiStyleChosenKey)
        let policyRaw = UserDefaults.standard.string(forKey: Self.contextPolicyKey) ?? ""
        self.contextPolicy = ContextPolicy(rawValue: policyRaw) ?? .balanced
        self.usageLedger = Self.loadJSON(UsageLedger.self, key: Self.ledgerKey) ?? .zero
        self.priceRules = Self.loadJSON([PriceRule].self, key: Self.priceRulesKey) ?? []
        self.autoUpdatePrices = UserDefaults.standard.object(forKey: Self.autoUpdatePricesKey) as? Bool ?? true
        self.installedPlugins = Self.loadJSON([InstalledPlugin].self, key: Self.pluginsKey) ?? []
        self.sessionDisabledPlugins = Self.loadJSON([String: [String]].self, key: Self.sessionPluginsKey) ?? [:]
        let savedCloud = UserDefaults.standard.object(forKey: Self.iCloudSyncKey) as? Bool ?? false
        // iCloud 不可用时（未登录 / TrollStore 无签名）强制关闭，避免误导用户。
        self.iCloudSyncEnabled = iCloudSyncService.isAvailable ? savedCloud : false

        // 先加载上次缓存的目录，界面立即可用；网络刷新是可选增强。
        if let cached = PriceCatalogService.loadCached() {
            self.catalogRules = PriceCatalogService.rules(from: cached)
            self.catalogSummary = Self.catalogDescription(cached, synced: PriceCatalogService.lastSyncDate)
        }

        // 插件索引同理：缓存优先，网络刷新是可选增强。
        if let cached = PluginIndexService.loadCached() {
            self.pluginIndex = cached.plugins
            self.pluginIndexSummary = Self.pluginIndexDescription(cached, synced: PluginIndexService.lastSyncDate)
        }

        load()
    }

    /// 目录状态描述：来源、模型数、生成时间、本地同步时间。
    private static func catalogDescription(_ catalog: PriceCatalog, synced: Date?) -> String {
        let generated = PriceCatalogService.formattedGeneratedAt(catalog)
        let when = synced.map { "同步于 \(Self.shortDate($0))" } ?? "已缓存"
        return "\(catalog.modelCount) 个模型 · \(generated) · \(when)"
    }

    private static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// 插件索引状态描述：数量、生成时间、本地同步时间。
    private static func pluginIndexDescription(_ index: PluginIndex, synced: Date?) -> String {
        let generated = PluginIndexService.formattedGeneratedAt(index)
        let when = synced.map { "同步于 \(shortDate($0))" } ?? "已缓存"
        return "\(index.pluginCount) 个插件 · \(generated) · \(when)"
    }

    var colorScheme: ColorScheme? {
        switch theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var activePreset: ModelPreset? {
        presets.first { $0.id == selectedPresetID } ?? presets.first
    }

    // MARK: - 会话

    func createSession() -> ChatSession {
        let session = ChatSession()
        sessions.insert(session, at: 0)
        persistSessions()
        // P3：onSessionCreate 钩子（fire-and-forget，不阻塞建会话）。
        // 钩子的 appendSystem 片段写入会话级临时存储，下次请求由 onBeforeRequest 读取。
        let sessionID = session.id
        Task { [weak self] in
            guard let self else { return }
            let context = PluginHookContext(
                event: .onSessionCreate,
                sessionID: sessionID.uuidString
            )
            let result = await PluginHookService.run(
                event: .onSessionCreate,
                sessionID: sessionID,
                context: context,
                appState: self
            )
            if !result.appendSystem.isEmpty {
                self.sessionHookAdditions[sessionID.uuidString] = result.appendSystem
            }
        }
        return session
    }

    /// P3：会话由 onSessionCreate 钩子注入的系统提示词片段（内存态，重启后丢失）。
    @Published var sessionHookAdditions: [String: [String]] = [:]

    func deleteSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        sessionDisabledPlugins.removeValue(forKey: id.uuidString)
        try? store.deleteSession(id: id)
    }

    /// 批量删除。逐个调用 store 删除，保证 SwiftData 级联清理消息。
    func deleteSessions(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        sessions.removeAll { ids.contains($0.id) }
        for id in ids {
            sessionDisabledPlugins.removeValue(forKey: id.uuidString)
            try? store.deleteSession(id: id)
        }
    }

    /// 批量归档 / 取消归档。
    func setArchived(_ archived: Bool, for ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        for index in sessions.indices where ids.contains(sessions[index].id) {
            sessions[index].isArchived = archived
            sessions[index].updatedAt = now
        }
        persistSessions()
    }

    func updateSession(_ session: ChatSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[index] = session
        persistSessions()
    }

    /// 供 ChatSessionContainer 写回消息：避免整体替换数组导致其他视图抖动。
    func updateMessages(_ messages: [ChatMessage], for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].messages = messages
        sessions[index].updatedAt = Date()
        persistSessions()
    }

    // MARK: - 模型预设

    func upsertPreset(_ preset: ModelPreset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        selectedPresetID = preset.id
        try? store.upsertPresets(presets)
    }

    func removePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        if selectedPresetID == id { selectedPresetID = presets.first?.id }
        try? store.upsertPresets(presets)
    }

    // MARK: - 工具

    func upsertTool(_ tool: ToolDefinition) {
        if let index = tools.firstIndex(where: { $0.id == tool.id }) {
            tools[index] = tool
        } else {
            tools.append(tool)
        }
        try? store.upsertTools(tools)
    }

    func removeTool(id: UUID) {
        tools.removeAll { $0.id == id }
        try? store.upsertTools(tools)
    }

    // MARK: - 插件

    /// 安装或升级插件：按 manifest.id 去重，已存在则替换清单并保留启用状态。
    /// 内置插件来源不可被导入覆盖来源标记。
    @discardableResult
    func installPlugin(_ manifest: PluginManifest, source: PluginSource) -> InstalledPlugin {
        if let index = installedPlugins.firstIndex(where: { $0.manifest.id == manifest.id }) {
            let previous = installedPlugins[index]
            // 升级保留用户已有的启用/授权状态，仅替换清单内容。
            let updated = InstalledPlugin(
                id: previous.id,
                manifest: manifest,
                isEnabled: previous.isEnabled,
                installedAt: Date(),
                source: previous.source == .bundled ? .bundled : source,
                scriptAuthorized: previous.scriptAuthorized,
                // 新清单里已移除的权限不再保留，避免授权范围意外扩大。
                grantedPermissions: previous.grantedPermissions.filter { manifest.permissions.contains($0) }
            )
            installedPlugins[index] = updated
            LogService.shared.info("插件已升级：\(manifest.name) \(manifest.version)", subsystem: "Plugin")
            return updated
        }
        let installed = InstalledPlugin(manifest: manifest, isEnabled: true, source: source)
        installedPlugins.append(installed)
        LogService.shared.info("插件已安装：\(manifest.name) \(manifest.version)", subsystem: "Plugin")
        return installed
    }

    /// 卸载插件：内置插件不允许卸载（UI 层也禁用此操作）。
    func removePlugin(id: UUID) {
        guard let plugin = installedPlugins.first(where: { $0.id == id }), plugin.source != .bundled else { return }
        installedPlugins.removeAll { $0.id == id }
        LogService.shared.info("插件已卸载：\(plugin.manifest.name)", subsystem: "Plugin")
    }

    /// 切换插件启用状态。
    func setPluginEnabled(id: UUID, enabled: Bool) {
        guard let index = installedPlugins.firstIndex(where: { $0.id == id }) else { return }
        installedPlugins[index].isEnabled = enabled
    }

    /// 授权/撤销插件的脚本执行（默认关闭）。脚本能力风险高，必须用户显式授权。
    /// P3 起覆盖所有脚本贡献（工具脚本 / 钩子脚本 / 脚本上下文提供者）。
    func setPluginScriptAuthorized(id: UUID, authorized: Bool) {
        guard let index = installedPlugins.firstIndex(where: { $0.id == id }),
              installedPlugins[index].containsAnyScript else { return }
        installedPlugins[index].scriptAuthorized = authorized
        LogService.shared.info(
            authorized ? "已授权插件脚本执行：\(installedPlugins[index].manifest.name)" : "已撤销插件脚本授权：\(installedPlugins[index].manifest.name)",
            subsystem: "Script"
        )
    }

    /// P3：授予/撤销插件的某项危险能力。技能必须在清单声明范围内。
    func setPluginPermission(id: UUID, permission: PluginPermission, granted: Bool) {
        guard let index = installedPlugins.firstIndex(where: { $0.id == id }),
              installedPlugins[index].manifest.permissions.contains(permission) else { return }
        var set = Set(installedPlugins[index].grantedPermissions)
        if granted { set.insert(permission) } else { set.remove(permission) }
        installedPlugins[index].grantedPermissions = set.sorted { $0.rawValue < $1.rawValue }
        LogService.shared.info(
            "\(granted ? "授予" : "撤销")插件能力 \(permission.title)：\(installedPlugins[index].manifest.name)",
            subsystem: "Plugin"
        )
    }

    /// P3：某会话内生效的插件钩子（全局脚本授权已开启的才返回，避免未授权脚本被执行）。
    func effectiveHooks(in sessionID: UUID) -> [(plugin: InstalledPlugin, hook: PluginHook)] {
        pluginsActive(in: sessionID).flatMap { plugin in
            plugin.manifest.hooks.map { (plugin: plugin, hook: $0) }
        }
    }

    /// P3：某会话内生效的上下文提供者（脚本类需脚本授权）。
    func effectiveContextProviders(in sessionID: UUID) -> [(plugin: InstalledPlugin, provider: ContextProviderDefinition)] {
        pluginsActive(in: sessionID).flatMap { plugin in
            plugin.manifest.contextProviders.compactMap { provider -> (InstalledPlugin, ContextProviderDefinition)? in
                if provider.source == .script && !plugin.scriptAuthorized { return nil }
                return (plugin, provider)
            }
        }
    }

    /// 是否已存在同 id 插件（URL 安装前判重）。
    func hasPlugin(id: String) -> Bool {
        installedPlugins.contains { $0.manifest.id == id }
    }

    /// 从已确认的插件安装请求拉取并校验清单，然后安装。结果写入 pluginInstallMessage。
    func confirmPluginInstall() async {
        guard let request = pendingPluginInstall else { return }
        pendingPluginInstall = nil
        do {
            let manifest: PluginManifest
            if let base64 = request.embeddedBase64,
               let data = Data(base64Encoded: base64) ?? base64.data(using: .utf8) {
                manifest = try PluginService.parse(data)
            } else if let urlString = request.manifestURL,
                      let url = URL(string: urlString),
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                var urlRequest = URLRequest(url: url)
                urlRequest.timeoutInterval = 20
                let (data, response) = try await URLSession.shared.data(for: urlRequest)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw PluginError.invalidJSON("远程返回 HTTP \(http.statusCode)")
                }
                manifest = try PluginService.parse(data)
            } else {
                throw PluginError.invalidJSON("未提供有效的清单地址或数据")
            }
            let installed = installPlugin(manifest, source: .url)
            pluginInstallMessage = "已安装插件「\(installed.manifest.name)」（\(installed.manifest.version)）"
        } catch {
            LogService.shared.error("插件安装失败: \(error.localizedDescription)", subsystem: "Plugin")
            pluginInstallMessage = "插件安装失败：\(error.localizedDescription)"
        }
    }

    /// 从本地 JSON 文本/文件数据安装插件（导入页调用）。
    func installPluginFromData(_ data: Data, source: PluginSource = .imported) throws -> InstalledPlugin {
        let manifest = try PluginService.parse(data)
        return installPlugin(manifest, source: source)
    }

    /// 取消插件安装请求。
    func dismissPluginInstall() {
        pendingPluginInstall = nil
    }

    // MARK: - 加载与种子数据

    private func load() {
        do {
            sessions = try store.fetchSessions()
            presets = try store.fetchPresets()
            tools = try store.fetchTools()
            promptTemplates = try store.fetchPromptTemplates()
            systemPrompt = try store.fetchSystemPrompt() ?? "你是一个有帮助的 AI 助手。"
            selectedPresetID = presets.first?.id
            WidgetBridge.writeSnapshot(sessions: sessions)

            // 首次启动写入种子数据
            if !UserDefaults.standard.bool(forKey: Self.seededKey) {
                seedIfNeeded()
                persistAll()
                UserDefaults.standard.set(true, forKey: Self.seededKey)
            }

            // 内置插件随版本补齐：按 id 去重，只添加缺失项，不覆盖用户已有的禁用状态。
            seedBuiltInPlugins()
        } catch {
            LogService.shared.error("数据加载失败: \(error.localizedDescription)", subsystem: "AppState")
            loadError = error.localizedDescription
        }
    }

    /// 补齐随 App 附带的内置插件。老用户升级也能拿到，且保留其已有的启用/禁用状态。
    private func seedBuiltInPlugins() {
        var changed = false
        for manifest in PluginService.builtInManifests {
            guard !installedPlugins.contains(where: { $0.manifest.id == manifest.id }) else { continue }
            installedPlugins.append(InstalledPlugin(
                manifest: manifest,
                isEnabled: true,
                source: .bundled
            ))
            changed = true
        }
        if changed { Self.saveJSON(installedPlugins, key: Self.pluginsKey) }
    }

    private func seedIfNeeded() {
        if presets.isEmpty {
            presets = [ModelPreset(
                name: "示例预设",
                apiProtocol: .openAICompatible,
                baseURL: "https://api.example.com/v1/chat/completions",
                modelName: "example-model"
            )]
            selectedPresetID = presets.first?.id
        }
        if tools.isEmpty {
            tools = ToolDefinition.sampleData
        }
        if promptTemplates.isEmpty {
            promptTemplates = PromptTemplate.builtIns
        }
        if sessions.isEmpty {
            sessions = ChatSession.sampleData
        }
    }

    // MARK: - 提示词模板

    func upsertPromptTemplate(_ template: PromptTemplate) {
        if let index = promptTemplates.firstIndex(where: { $0.id == template.id }) {
            promptTemplates[index] = template
        } else {
            promptTemplates.append(template)
        }
        try? store.upsertPromptTemplates(promptTemplates)
    }

    func removePromptTemplate(id: UUID) {
        promptTemplates.removeAll { $0.id == id }
        try? store.upsertPromptTemplates(promptTemplates)
    }

    /// 恢复内置模板：保留 id 一致的内置项，补齐缺失项，不动用户自定义项。
    func restoreBuiltInTemplates() {
        for builtIn in PromptTemplate.builtIns {
            if !promptTemplates.contains(where: { $0.id == builtIn.id }) {
                promptTemplates.append(builtIn)
            }
        }
        try? store.upsertPromptTemplates(promptTemplates)
    }

    /// 导入会话后整体替换，并持久化。
    func replaceSessions(_ newSessions: [ChatSession]) {
        sessions = newSessions
        persistSessions()
    }

    /// 系统提示词写入（设置页编辑器保存时调用）。
    func saveSystemPrompt(_ prompt: String) {
        systemPrompt = prompt
        try? store.saveSystemPrompt(prompt)
    }

    // MARK: - 用量与计价

    /// 记录一次请求的 token 用量到全局账本。
    func recordUsage(_ usage: TokenUsage) {
        usageLedger.record(usage)
    }

    func resetUsageLedger() {
        usageLedger = .zero
    }

    // MARK: - 价格目录更新

    /// 启动/定时调用。遵循 24h 节流；force 用于用户手动刷新。
    /// 失败时静默保留缓存目录与内置价，不影响使用。
    @MainActor
    func refreshPricesIfNeeded(force: Bool = false) async {
        guard force || autoUpdatePrices else { return }
        guard PriceCatalogService.shouldRefresh(
            force: force,
            interval: PriceCatalogService.defaultRefreshInterval
        ) else { return }

        isRefreshingPrices = true
        defer { isRefreshingPrices = false }
        do {
            let catalog = try await PriceCatalogService.fetch()
            PriceCatalogService.saveCached(catalog)
            catalogRules = PriceCatalogService.rules(from: catalog)
            catalogSummary = Self.catalogDescription(catalog, synced: PriceCatalogService.lastSyncDate)
            LogService.shared.info("价格目录已同步：\(catalog.modelCount) 个模型", subsystem: "Price")
        } catch {
            LogService.shared.warning("价格目录同步失败: \(error.localizedDescription)", subsystem: "Price")
            if let cached = PriceCatalogService.loadCached() {
                catalogSummary = Self.catalogDescription(cached, synced: PriceCatalogService.lastSyncDate) + "（更新失败，使用缓存）"
            } else {
                catalogSummary = "价格目录暂不可用，使用内置参考价"
            }
        }
    }

    // MARK: - 插件索引更新

    /// 启动/定时调用。遵循 24h 节流；force 用于用户手动刷新。
    /// 失败时静默保留缓存索引，不影响使用。
    @MainActor
    func refreshPluginIndexIfNeeded(force: Bool = false) async {
        guard PluginIndexService.shouldRefresh(
            force: force,
            interval: PluginIndexService.defaultRefreshInterval
        ) else { return }

        isRefreshingPluginIndex = true
        defer { isRefreshingPluginIndex = false }
        do {
            let index = try await PluginIndexService.fetch()
            PluginIndexService.saveCached(index)
            pluginIndex = index.plugins
            pluginIndexSummary = Self.pluginIndexDescription(index, synced: PluginIndexService.lastSyncDate)
            LogService.shared.info("插件索引已同步：\(index.pluginCount) 个插件", subsystem: "Plugin")
        } catch {
            LogService.shared.warning("插件索引同步失败: \(error.localizedDescription)", subsystem: "Plugin")
            if let cached = PluginIndexService.loadCached() {
                pluginIndexSummary = Self.pluginIndexDescription(cached, synced: PluginIndexService.lastSyncDate) + "（更新失败，使用缓存）"
            } else {
                pluginIndexSummary = "在线插件索引暂不可用"
            }
        }
    }

    /// 从在线索引安装插件：直接安装内嵌 manifest（已完成本地校验）。
    @discardableResult
    func installPluginFromIndex(_ entry: PluginIndexEntry) -> InstalledPlugin {
        installPlugin(entry.manifest, source: .url)
    }

    // MARK: - 外部意图处理

    /// 处理 URL Scheme 路由。主线程调用（onOpenURL）。
    func handleDeepLink(_ url: URL) {
        switch DeepLinkService.parse(url) {
        case .new:
            _ = createSession()
            LogService.shared.info("URL Scheme: 新建会话", subsystem: "DeepLink")
        case .chat(let id):
            if sessions.contains(where: { $0.id == id }) {
                navigateToSessionID = id
            } else {
                LogService.shared.warning("URL Scheme: 会话 \(id) 不存在", subsystem: "DeepLink")
            }
        case .share(let payload):
            incomingShare = payload
            LogService.shared.info("URL Scheme: 收到分享内容", subsystem: "DeepLink")
        case .pluginInstall(let request):
            pendingPluginInstall = request
            LogService.shared.info("URL Scheme: 收到插件安装请求", subsystem: "DeepLink")
        case .unknown:
            LogService.shared.warning("URL Scheme: 无法识别 \(url.absoluteString)", subsystem: "DeepLink")
        }
    }

    /// 把分享内容变成新会话草稿，并把文本填入输入框。
    func acceptShareAsNewSession(_ payload: SharedPayload) {
        _ = createSession()
        pendingDraft = payload.composedText
        incomingShare = nil
    }

    /// 丢弃分享内容。
    func dismissShare() {
        incomingShare = nil
    }

    /// App 启动/回前台时，拉取 Share Extension 写入的待处理内容。
    func drainSharedPayloads() {
        let items = SharedStoreKeys.drainPendingPayloads()
        guard let first = items.first else { return }
        // 多条时只处理第一条，其余丢弃并记日志；避免弹窗堆积。
        if items.count > 1 {
            LogService.shared.info("忽略 \(items.count - 1) 条重复分享", subsystem: "Share")
        }
        incomingShare = first
    }

    // MARK: - iCloud 同步（本地优先）

    /// 设置页切换同步开关。开启前检查可用性；开启时立即上传一次当前会话。
    func setiCloudSync(_ enabled: Bool) {
        guard enabled && !iCloudSyncService.isAvailable else {
            iCloudSyncEnabled = false
            return
        }
        iCloudSyncEnabled = enabled
        if enabled { uploadToiCloud() }
    }

    /// 启动时从 iCloud 合并会话（本地为主，云端更新更晚者覆盖）。
    func mergeFromiCloudIfNeeded() {
        guard iCloudSyncEnabled, iCloudSyncService.isAvailable else { return }
        if let merged = iCloudSyncService.merge(remoteInto: sessions) {
            sessions = merged
            try? store.upsertSessions(sessions)
        }
    }

    /// 手动/关键节点上传会话到 iCloud。
    func uploadToiCloud() {
        guard iCloudSyncEnabled, iCloudSyncService.isAvailable else { return }
        iCloudSyncService.upload(sessions: sessions)
    }

    // MARK: - UserDefaults JSON 辅助（轻量单值，不入 Store）

    private static func loadJSON<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func saveJSON<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    // MARK: - 持久化辅助

    private func persistSessions() {
        try? store.upsertSessions(sessions)
        WidgetBridge.writeSnapshot(sessions: sessions)
    }

    private func persistAll() {
        try? store.upsertSessions(sessions)
        try? store.upsertPresets(presets)
        try? store.upsertTools(tools)
        try? store.upsertPromptTemplates(promptTemplates)
        try? store.saveSystemPrompt(systemPrompt)
    }
}
