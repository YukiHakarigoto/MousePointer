//
//  ProjectEditorSheet.swift
//  MousePointer
//
//  「项目信息」与「发布到创意工坊」合并成一个表单：
//  - 项目信息始终展示，是发布内容的唯一事实来源
//  - 发布区可折叠，只保留线上专属字段（可见性、更新说明）
//
//  版本号由 App 帮作者维护：再次发布自动预填次版本，提供「大版本更新」；
//  低于线上版本时直接标红禁止发布。
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ProjectEditorSheet: View {
    @Environment(\.openWindow) private var openWindow
    /// 打开表单的入口：项目信息（默认折叠创意工坊）/ 发布（展开并勾选）
    enum EntryMode {
        case projectInfo
        case publish
    }

    let themeName: String
    let workingFolder: URL?
    @Binding var themeInfo: ThemeProject
    let onClose: () -> Void
    var entryMode: EntryMode = .projectInfo

    // MARK: 草稿

    @State private var draftName = ""
    @State private var draftDescription = ""
    /// 是否使用 Steam 昵称作为作者名（默认勾选）
    @State private var useSteamNickname = true
    @State private var draftAuthorCustom = ""
    @State private var draftVersion = "1.0"
    @State private var draftTags: [String] = []
    @State private var draftLicense: ThemeLicense = .allRightsReserved
    /// 许可证问答（普通用户用问话方式，专家可直接选协议）
    @State private var licenseAllowsSharing = true
    @State private var licenseAdaptation: LicenseAdaptation = .allowed
    @State private var licenseAllowsCommercial = true
    @State private var licenseIsPublicDomain = false
    @State private var newTagText = ""
    /// 标签行内批量编辑
    @State private var tagBatchEditing = false
    @State private var tagBatchText = ""
    @FocusState private var tagBatchFocused: Bool
    /// 「大版本更新」每次打开表单只允许点一次
    @State private var majorBumpUsed = false
    /// 非 Steam 版本点发布时的提示
    @State private var showNonSteamAlert = false
    /// 是否要发布到创意工坊（创意工坊一节里的复选框）
    @State private var publishIntent = false
    /// 上一次保存时的字段快照，用来判断有没有未保存修改
    @State private var savedSnapshot: ProjectDraftSnapshot?
    /// 关闭时提示是否不保存
    @State private var showDiscardAlert = false
    /// 保存后短暂显示「已保存」
    @State private var savedFlash = false
    @State private var draftAuthorURL = ""
    @State private var draftProjectURL = ""
    /// 线上预览图背景：自动取色 / 作者手动 H/S/L
    @State private var draftPosterBackground = PosterBackground()
    /// 自动取色的结果（用于切到手动时回填滑块）
    @State private var autoBackgroundPalette: ThemeColorPalette?
    /// 滑块拖动时防抖用的任务
    @State private var previewRegenerateTask: Task<Void, Never>?
    /// 是否处于「从状态总览取色」模式
    @State private var isPickingBackgroundColor = false
    /// 直接输入的颜色值（#RRGGBB）
    @State private var hexColorText = ""
    @FocusState private var hexColorFocused: Bool

    // MARK: 发布


    @State private var visibility = "public"
    @State private var updateNotes = ""
    /// 失败时如果 Steam 已经建出了作品，记下 ID：界面上给出「打开作品页面」的入口，
    /// 并提示重试会补内容、不会重复新建。
    @State private var failedPublishedFileID: UInt64?
    /// 新建作品 / 更新自己已有的线上作品
    @State private var publishDestination: PublishDestination = .newItem
    @State private var myPublishedItems: [WorkshopItem] = []
    @State private var isLoadingMyItems = false
    @State private var myItemsError: String?
    @State private var selectedExistingPublishedID: UInt64?
    @State private var myItemsLoaded = false
    /// 选中线上作品对应的线上版本（本地记录或从线上描述解析）
    @State private var selectedOnlineVersion: String?
    @State private var isResolvingOnlineVersion = false
    @State private var phase: Phase = .editing
    @State private var progress: WorkshopPublishProgress?
    @State private var result: WorkshopPublishResult?
    @State private var errorMessage: String?
    @State private var needsLegalAgreement = false
    /// 用户根里的主题带着别人的工坊信息时，发布前必须确认授权
    @State private var ownershipConfirmed = false

    // MARK: 预览图

    @State private var generatedPoster: NSImage?
    @State private var generatedOverview: NSImage?
    @State private var customPosterURL: URL?
    @State private var savedPosterURL: URL?
    @State private var draftSaveError: String?
    @State private var imageErrorMessage: String?
    @State private var isGeneratingPreviews = false

    private enum Phase: Equatable {
        case editing
        case publishing
        case done
    }

    private enum PublishDestination: Hashable {
        case newItem
        /// 直接更新当前项目关联的那个线上作品
        case updateCurrent
        /// 从自己已发布的其它作品里选一个更新
        case updateOther
    }

    /// 作品是否允许改编/衍生
    private enum LicenseAdaptation: Hashable, CaseIterable, Identifiable {
        case allowed
        case sameLicense
        case notAllowed

        var id: Self { self }

        var title: String {
            switch self {
            case .allowed:     return L("允许")
            case .sameLicense: return L("允许，但衍生作品也必须使用相同许可证")
            case .notAllowed:  return L("不允许改编")
            }
        }
    }

    /// 由问答答案推导许可证
    private func resolvedLicenseFromAnswers() -> ThemeLicense {
        if licenseIsPublicDomain { return .cc0 }
        guard licenseAllowsSharing else { return .allRightsReserved }
        switch licenseAdaptation {
        case .notAllowed:
            return licenseAllowsCommercial ? .ccByNd : .ccByNcNd
        case .sameLicense:
            return licenseAllowsCommercial ? .ccBySa : .ccByNcSa
        case .allowed:
            return licenseAllowsCommercial ? .ccBy : .ccByNc
        }
    }

    /// 反向映射：已有许可证 → 问答答案
    private func syncLicenseAnswers(from license: ThemeLicense) {
        licenseIsPublicDomain = (license == .cc0)
        switch license {
        case .allRightsReserved:
            licenseAllowsSharing = false
            licenseAdaptation = .notAllowed
            licenseAllowsCommercial = false
        case .cc0:
            licenseAllowsSharing = true
            licenseAdaptation = .allowed
            licenseAllowsCommercial = true
        case .ccBy:
            licenseAllowsSharing = true
            licenseAdaptation = .allowed
            licenseAllowsCommercial = true
        case .ccBySa:
            licenseAllowsSharing = true
            licenseAdaptation = .sameLicense
            licenseAllowsCommercial = true
        case .ccByNd:
            licenseAllowsSharing = true
            licenseAdaptation = .notAllowed
            licenseAllowsCommercial = true
        case .ccByNc:
            licenseAllowsSharing = true
            licenseAdaptation = .allowed
            licenseAllowsCommercial = false
        case .ccByNcSa:
            licenseAllowsSharing = true
            licenseAdaptation = .sameLicense
            licenseAllowsCommercial = false
        case .ccByNcNd:
            licenseAllowsSharing = true
            licenseAdaptation = .notAllowed
            licenseAllowsCommercial = false
        }
    }

    private func applyLicenseAnswers() {
        draftLicense = resolvedLicenseFromAnswers()
    }

    private var folder: URL {
        workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
    }

    private var steamStatus: SteamStatus { SteamService.shared.currentStatus() }
    private var steamNickname: String { steamStatus.steamName }
    private var lastPublishedVersion: String? { themeInfo.workshop?.lastPublishedVersion }
    /// 官网版（没有 Steam 组件）：发布按钮弹提示而不是禁用
    private var isNonSteamBuild: Bool {
        if case .runtimeLibraryMissing = steamStatus.unavailableReason { return true }
        return false
    }

    /// 本地记录的工坊作品是否由当前账号发布。
    /// 导入别人的作品时会带着原作者的工坊信息，但**不能**去更新原作者的条目。
    private var isPublishedByMe: Bool {
        ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: themeInfo.workshop?.isPublished == true,
            ownerSteamID: themeInfo.workshop?.steamId.flatMap(UInt64.init),
            currentSteamID: steamStatus.steamID == 0 ? nil : steamStatus.steamID
        )
    }

    /// 本地记录关联的线上作品（仅当是自己发布的）
    private var linkedPublishedFileID: UInt64? {
        guard isPublishedByMe else { return nil }
        return themeInfo.workshop?.publishedFileId.flatMap(UInt64.init)
    }

    /// 当前发布方式最终要更新的线上作品 ID
    private var effectiveExistingPublishedID: UInt64? {
        switch publishDestination {
        case .newItem:        return nil
        case .updateCurrent:  return linkedPublishedFileID
        case .updateOther:    return selectedExistingPublishedID
        }
    }

    /// 是否处于更新线上作品状态
    private var isUpdating: Bool {
        publishDestination != .newItem && effectiveExistingPublishedID != nil
    }

    /// 更新时的线上版本：当前作品用本地记录；其它作品用解析结果
    private var comparisonPublishedVersion: String? {
        guard isUpdating else { return nil }
        if publishDestination == .updateCurrent {
            return lastPublishedVersion ?? selectedOnlineVersion
        }
        if effectiveExistingPublishedID == linkedPublishedFileID, let last = lastPublishedVersion {
            return last
        }
        return selectedOnlineVersion
    }
    private var versionIsTooLow: Bool {
        ProjectVersion.isLowerThanPublished(draftVersion, lastPublished: comparisonPublishedVersion)
    }
    /// 用户根 + 工坊信息里的作者不是当前用户（含未登录）→ 发布前需确认授权
    private var needsOwnershipDisclaimer: Bool {
        guard publishDestination == .newItem else { return false }
        guard let workshop = themeInfo.workshop, workshop.isPublished else { return false }
        let owner = workshop.steamId.flatMap(UInt64.init)
        let current = steamStatus.steamID
        return owner == nil || current == 0 || owner != current
    }

    /// 本次实际会发布的版本（更新且与线上相同时自动 +1）
    private var resolvedPublishVersion: String {
        ProjectVersion.resolvedPublishVersion(current: draftVersion,
                                              lastPublished: comparisonPublishedVersion,
                                              isUpdating: isUpdating)
    }

    /// 创意工坊一节里的版本说明
    private var publishVersionSentence: String {
        let target = resolvedPublishVersion
        if isUpdating {
            let idText = effectiveExistingPublishedID.map { " #\($0)" } ?? ""
            if effectiveExistingPublishedID == linkedPublishedFileID, let last = lastPublishedVersion {
                let typed = draftVersion.trimmingCharacters(in: .whitespacesAndNewlines)
                if target != typed {
                    return LF("将更新线上作品%@ 为 v%@（与线上 v%@ 相同，自动 +1）", idText, target, last)
                }
                return LF("将更新线上作品%@ 为 v%@（线上 v%@）", idText, target, last)
            }
            return LF("将更新线上作品%@ 为 v%@", idText, target)
        }
        if themeInfo.workshop?.isPublished == true, !isPublishedByMe {
            return LF("将作为新作品发布为 v%@（不会修改原作者的条目）", target)
        }
        return LF("将作为新作品发布为 v%@", target)
    }

    /// 「更新其他作品」候选：自己发布过的作品 + 本地已关联的那个
    private var existingItemOptions: [(id: UInt64, title: String, previewURL: URL?)] {
        var result: [(id: UInt64, title: String, previewURL: URL?)] = myPublishedItems.map {
            ($0.id, $0.title.isEmpty ? "#\($0.id)" : $0.title, $0.previewURL)
        }
        if let linked = linkedPublishedFileID, !result.contains(where: { $0.id == linked }) {
            result.insert((linked, "当前关联作品", nil), at: 0)
        }
        return result
    }

    /// 已创建作品的工坊页面地址（失败提示里用）
    private static func workshopItemURL(_ id: UInt64) -> URL {
        URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")!
    }

    private var canPublish: Bool {
        phase == .editing
            && !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && steamStatus.isAvailable
            && ProjectLink.isValid(draftAuthorURL)
            && ProjectLink.isValid(draftProjectURL)
            && (!needsOwnershipDisclaimer || ownershipConfirmed)
            && (publishDestination == .newItem || effectiveExistingPublishedID != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            // 项目信息与创意工坊是同级的两节，一起放在滚动区里
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 24) {
                        projectSection
                            .frame(width: 440, alignment: .leading)
                        posterSection
                            .frame(width: 310, alignment: .leading)
                    }

                    Divider()

                    workshopSection
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 420)

            Divider()
            footer
        }
        .frame(width: 860)
        .frame(minHeight: 900)
        .onAppear {
            if entryMode == .publish { publishIntent = true }
            loadDraft()
        }
        .onChange(of: publishIntent) { _, enabled in
            if enabled {
                Task { await loadMyPublishedItems() }
            }
        }
        .onChange(of: publishDestination) { _, destination in
            switch destination {
            case .newItem:
                return
            case .updateCurrent:
                selectedOnlineVersion = lastPublishedVersion
                guard steamStatus.isAvailable else { return }
                Task {
                    await loadMyPublishedItems()
                    if let id = linkedPublishedFileID {
                        await resolveOnlineVersion(for: id)
                    }
                }
            case .updateOther:
                if selectedExistingPublishedID == nil {
                    selectedExistingPublishedID = myPublishedItems
                        .first(where: { $0.id != linkedPublishedFileID })?.id
                        ?? existingItemOptions.first?.id
                }
                Task {
                    await loadMyPublishedItems()
                    if let id = selectedExistingPublishedID {
                        await resolveOnlineVersion(for: id)
                    }
                }
            }
        }
        .onChange(of: selectedExistingPublishedID) { _, id in
            guard publishDestination == .updateOther else { return }
            if let id {
                Task { await resolveOnlineVersion(for: id) }
            } else {
                selectedOnlineVersion = nil
            }
        }
        .alert("创意工坊不可用", isPresented: $showNonSteamAlert) {
            Button("前往官网") {
                if let url = URL(string: "https://yukihakarigoto.com/") {
                    ExternalLinkGuard.requestOpen(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("官网版本的 MousePointer 不包含 Steam 组件，无法发布到创意工坊。\n可以前往官网下载 Steam 版本。")
        }
        .alert("保存失败", isPresented: Binding(
            get: { draftSaveError != nil }, set: { if !$0 { draftSaveError = nil } }
        )) {
            Button("好", role: .cancel) { draftSaveError = nil }
        } message: {
            Text(draftSaveError ?? "")
        }
        .alert("关闭而不保存？", isPresented: $showDiscardAlert) {
            Button("不保存并关闭", role: .destructive) { onClose() }
            Button("返回编辑", role: .cancel) {}
        } message: {
            Text("你对项目信息或创意工坊设置的修改还没有保存。")
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.pencil")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("项目信息与发布")
                    .font(.headline)
                Text(themeName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if steamStatus.isAvailable, !steamNickname.isEmpty {
                HStack(spacing: 5) {
                    SteamAuthorAvatarView(steamID: steamStatus.steamID, size: 15)
                    Text(steamNickname)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 项目信息

    private var projectSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("项目信息")

            labeledField("名称") {
                TextField("给你的鼠标指针起个名字", text: $draftName)
                    .textFieldStyle(.roundedBorder)
            }

            labeledField("说明") {
                TextEditor(text: $draftDescription)
                    .font(.body)
                    .frame(height: 60)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                    )
            }

            labeledField("作者") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("作者名称", text: $draftAuthorCustom)
                        .textFieldStyle(.roundedBorder)
                        .disabled(useSteamNickname)

                    Toggle("使用 Steam 昵称", isOn: $useSteamNickname)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                        .onChange(of: useSteamNickname) { _, enabled in
                            // 勾上时把昵称填进文本框，取消勾选后可以直接在此基础上改
                            if enabled, !steamNickname.isEmpty {
                                draftAuthorCustom = steamNickname
                            }
                        }

                    if useSteamNickname, steamNickname.isEmpty {
                        Text("未登录 Steam，将使用上次记录的昵称")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            labeledField("版本") {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        TextField("1.0", text: $draftVersion)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(versionIsTooLow ? Color.red : Color.clear, lineWidth: 1.5)
                            )

                        Stepper("") {
                            draftVersion = ProjectVersion.bumpMinor(draftVersion, by: 1)
                        } onDecrement: {
                            draftVersion = ProjectVersion.bumpMinor(draftVersion, by: -1)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .help("上/下：增加或减少小版本号")

                        Button("大版本更新") {
                            guard !majorBumpUsed else { return }
                            let base = comparisonPublishedVersion ?? draftVersion
                            draftVersion = ProjectVersion.nextMajor(base)
                            majorBumpUsed = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(majorBumpUsed)
                        .help(majorBumpUsed ? "本次打开表单已用过一次" : "主版本 +1，次版本归零")
                        Spacer()
                    }
                    if versionIsTooLow {
                        Text(LF("低于线上版本 %@，发布时会自动改为 %@", comparisonPublishedVersion ?? "", resolvedPublishVersion))
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let last = comparisonPublishedVersion {
                        Text(LF("线上版本 %@，发布时会记录本次版本", last))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            labeledField("标签") {
                VStack(alignment: .leading, spacing: 6) {
                    if tagBatchEditing {
                        // 行内批量编辑：多行输入，一行一个或用逗号/空格分隔
                        VStack(alignment: .leading, spacing: 5) {
                            TextEditor(text: $tagBatchText)
                                .font(.body)
                                .scrollContentBackground(.hidden)
                                .focused($tagBatchFocused)
                                .frame(minHeight: 54, maxHeight: 84)
                                .padding(4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                                )
                                .onExitCommand { tagBatchEditing = false }

                            HStack(spacing: 8) {
                                Text("用逗号或空格分隔多个标签")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("完成", action: commitTagBatch)
                                Button {
                                    tagBatchEditing = false
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("取消批量编辑")
                            }
                        }
                    } else {
                        // 标签胶囊 + 右侧空白处（点一下进入批量编辑）
                        HStack(spacing: 0) {
                            if draftTags.isEmpty {
                                Button {
                                    beginTagBatchEditing()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus.circle")
                                        Text("点击批量添加标签")
                                    }
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            } else {
                                FlowTagsView(tags: draftTags) { tag in
                                    draftTags.removeAll { $0 == tag }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { beginTagBatchEditing() }
                                .help("点击标签区域空白处批量编辑标签")
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 6) {
                            TextField("输入标签后回车，可一次输入多个（逗号分隔）", text: $newTagText)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(addTag)
                            Button("添加", action: addTag)
                                .disabled(ThemeTagParser.merge(existing: draftTags, adding: newTagText) == draftTags)
                        }
                    }
                }
            }

            labeledField("版权 / 许可证") {
                VStack(alignment: .leading, spacing: 10) {
                    if licenseIsPublicDomain {
                        Text("CC0：任何人都可以自由分享、改编甚至商用，无需署名。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Picker("允许其他人分享或重新分发你的作品吗？",
                               selection: $licenseAllowsSharing) {
                            Text("允许").tag(true)
                            Text("不允许").tag(false)
                        }
                        .pickerStyle(.radioGroup)
                        .onChange(of: licenseAllowsSharing) { _, _ in
                            applyLicenseAnswers()
                        }

                        if licenseAllowsSharing {
                            Picker("允许其他人改编或修改你的作品吗？",
                                   selection: $licenseAdaptation) {
                                ForEach(LicenseAdaptation.allCases) { adaptation in
                                    Text(adaptation.title).tag(adaptation)
                                }
                            }
                            .pickerStyle(.radioGroup)
                            .onChange(of: licenseAdaptation) { _, _ in
                                applyLicenseAnswers()
                            }

                            Picker("允许将你的作品用于商业用途吗？",
                                   selection: $licenseAllowsCommercial) {
                                Text("允许").tag(true)
                                Text("不允许").tag(false)
                            }
                            .pickerStyle(.radioGroup)
                            .onChange(of: licenseAllowsCommercial) { _, _ in
                                applyLicenseAnswers()
                            }

                            Label("建议选择「不允许」，避免作品被他人商业转售。",
                                  systemImage: "lightbulb")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    licenseSummaryBox

                    Toggle("放弃所有权利（CC0 公共领域）", isOn: $licenseIsPublicDomain)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                        .onChange(of: licenseIsPublicDomain) { _, _ in
                            applyLicenseAnswers()
                        }

                    DisclosureGroup("直接选择许可证（了解 CC 协议的用户）") {
                        Picker("", selection: Binding(
                            get: { draftLicense },
                            set: { license in
                                draftLicense = license
                                // 只有专家直接改许可证时才反向同步问答，
                                // 普通问答切换不要覆盖用户已有答案
                                syncLicenseAnswers(from: license)
                            }
                        )) {
                            ForEach(ThemeLicense.allCases) { license in
                                Text(license.title).tag(license)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    .font(.caption)
                }
            }

            labeledField("作者主页链接（可选）") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        linkTextField("https://space.bilibili.com/…", text: $draftAuthorURL)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(linkInvalid(draftAuthorURL) ? Color.red : Color.clear,
                                            lineWidth: 1.5)
                            )
                        pasteButton(for: $draftAuthorURL)
                    }
                    if linkInvalid(draftAuthorURL) {
                        Text("链接格式不正确，需要 http:// 或 https:// 开头")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if !draftAuthorURL.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("例如作者的哔哩哔哩个人空间")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            labeledField("项目发布页链接（可选）") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        linkTextField("https://www.bilibili.com/video/…", text: $draftProjectURL)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(linkInvalid(draftProjectURL) ? Color.red : Color.clear,
                                            lineWidth: 1.5)
                            )
                        pasteButton(for: $draftProjectURL)
                    }
                    if linkInvalid(draftProjectURL) {
                        Text("链接格式不正确，需要 http:// 或 https:// 开头")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if !draftProjectURL.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("例如介绍这套鼠标指针的宣传视频地址")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 主预览图

    private var posterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("预览图")

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    imagePreview(title: "封面", image: posterImage, isCustom: customPosterURL != nil,
                                 size: CGSize(width: 150, height: 150))
                    HStack(spacing: 10) {
                        Button("替换封面…") { pickCustomPoster() }
                            .buttonStyle(.link)
                            .font(.caption)
                        if customPosterURL != nil {
                            Button("恢复自动生成") {
                                imageErrorMessage = nil
                                customPosterURL = nil
                                regeneratePreviews()
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                        Spacer()
                    }
                }
                imagePreview(title: "详情", image: generatedOverview, isCustom: false,
                             size: CGSize(width: 150, height: 78))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("背景颜色")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Toggle("自动取色（根据鼠标指针颜色）", isOn: $draftPosterBackground.automatic)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .onChange(of: draftPosterBackground.automatic) { _, automatic in
                        // 切到手动时，用当前自动结果作为回填起点
                        if automatic { isPickingBackgroundColor = false }
                        if !automatic, let palette = autoBackgroundPalette {
                            let hsl = ThemeColorPalette.hslComponents(of: palette.backgroundTop)
                            draftPosterBackground.hue = hsl.hue
                            draftPosterBackground.saturation = hsl.saturation
                            draftPosterBackground.lightness = hsl.lightness
                        }
                        schedulePreviewRegeneration()
                    }

                HStack(spacing: 6) {
                    ColorPicker("", selection: backgroundColorBinding, supportsOpacity: false)
                        .labelsHidden()
                        .help("打开系统取色面板")
                    TextField("#RRGGBB", text: $hexColorText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 84)
                        .focused($hexColorFocused)
                        .onSubmit(commitHexColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(hexColorInvalid ? Color.red : Color.clear,
                                        lineWidth: 1.2)
                        )
                    Spacer()
                    Button(isPickingBackgroundColor ? "取消取色" : "从鼠标指针状态取色") {
                        isPickingBackgroundColor.toggle()
                    }
                    .controlSize(.small)
                    .help("点选详情图里的颜色作为背景")
                }
                .disabled(draftPosterBackground.automatic)

                if hexColorInvalid {
                    Text("颜色值格式： #RRGGBB（也支持 #RGB）")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }

                if isPickingBackgroundColor && !draftPosterBackground.automatic {
                    overviewColorPicker
                }

            }

            Text(customPosterURL == nil
                 ? "背景色默认取自鼠标指针主色，也可以手动调整。"
                 : "正在使用你选择的封面；详情图始终自动生成。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let imageErrorMessage {
                Label(imageErrorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onChange(of: draftPosterBackground) { _, _ in
            // 颜色从取色器/取色/自动切换而来时同步到输入框
            guard !hexColorFocused else { return }
            let hex = currentHexColor
            if hexColorText != hex { hexColorText = hex }
        }
        .onChange(of: hexColorFocused) { _, focused in
            // 输入完成（失焦）时提交；非法则还原
            if !focused { commitHexColor() }
        }
        .onChange(of: autoBackgroundPalette) { _, _ in
            // 自动取色结果算好后，把色块/颜色值同步成实际颜色
            guard !hexColorFocused else { return }
            let hex = currentHexColor
            if hexColorText != hex { hexColorText = hex }
        }
    }

    private var posterImage: NSImage? {
        if let customPosterURL, let image = NSImage(contentsOf: customPosterURL) { return image }
        return generatedPoster
    }

    /// 当前手动背景色（给系统颜色选择器）
    private var backgroundColorBinding: Binding<Color> {
        Binding(
            get: {
                if draftPosterBackground.automatic, let palette = autoBackgroundPalette {
                    return Color(nsColor: palette.backgroundTop.nsColor)
                }
                return Color(nsColor: ThemeColorPalette.color(
                    hue: draftPosterBackground.hue,
                    saturation: draftPosterBackground.saturation,
                    lightness: draftPosterBackground.lightness
                ).nsColor)
            },
            set: { newColor in
                let converted = NSColor(newColor).usingColorSpace(.sRGB) ?? .gray
                let rgb = RGBColor(red: converted.redComponent,
                                   green: converted.greenComponent,
                                   blue: converted.blueComponent)
                applyBackgroundColor(rgb, resyncHex: true)
            }
        )
    }

    /// 当前背景色的十六进制表示
    private var currentHexColor: String {
        if draftPosterBackground.automatic, let palette = autoBackgroundPalette {
            return ThemeColorPalette.hexString(from: palette.backgroundTop)
        }
        return ThemeColorPalette.hexString(from: ThemeColorPalette.color(
            hue: draftPosterBackground.hue,
            saturation: draftPosterBackground.saturation,
            lightness: draftPosterBackground.lightness
        ))
    }

    private var hexColorInvalid: Bool {
        !hexColorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ThemeColorPalette.color(fromHex: hexColorText) == nil
    }

    private func commitHexColor() {
        guard let color = ThemeColorPalette.color(fromHex: hexColorText) else {
            hexColorText = currentHexColor
            return
        }
        applyBackgroundColor(color, resyncHex: true)
    }

    /// 应用一个颜色作为背景（自动换算成 H/S/L）
    private func applyBackgroundColor(_ color: RGBColor, resyncHex: Bool) {
        let hsl = ThemeColorPalette.hslComponents(of: color)
        draftPosterBackground.automatic = false
        draftPosterBackground.hue = hsl.hue
        draftPosterBackground.saturation = hsl.saturation
        draftPosterBackground.lightness = hsl.lightness
        if resyncHex {
            hexColorText = ThemeColorPalette.hexString(from: color)
        }
        schedulePreviewRegeneration()
    }

    /// 取色模式：点状态总览上任意位置，取该像素颜色作为背景
    @ViewBuilder
    private var overviewColorPicker: some View {
        if let image = generatedOverview {
            VStack(alignment: .leading, spacing: 4) {
                Text("点击下面的状态总览取色")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                GeometryReader { geo in
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture().onEnded { value in
                                let nx = value.location.x / max(geo.size.width, 1)
                                let ny = value.location.y / max(geo.size.height, 1)
                                pickBackgroundColor(atNormalized: CGPoint(x: nx, y: ny))
                            }
                        )
                }
                .frame(width: 310, height: 155)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.accentColor, lineWidth: 1.5)
                )
            }
        }
    }

    private func pickBackgroundColor(atNormalized point: CGPoint) {
        guard let image = generatedOverview,
              let color = ThemeColorPalette.color(atNormalized: point, in: image) else { return }
        applyBackgroundColor(color, resyncHex: true)
        isPickingBackgroundColor = false
    }
    private func imagePreview(title: String,
                              image: NSImage?,
                              isCustom: Bool,
                              size: CGSize = CGSize(width: 112, height: 112)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(L(title))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if isCustom {
                    Text("自定义")
                        .font(.caption2)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.18)))
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.06))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .padding(2)
                } else if isGeneratingPreviews {
                    ProgressView().scaleEffect(0.6)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - 发布区

    private var workshopSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("创意工坊")
                Spacer()
                Text(publishStateSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("发布至创意工坊", isOn: $publishIntent)
                .toggleStyle(.checkbox)
                .font(.callout)

            if publishIntent {
                Text(publishVersionSentence)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                publishContent
            } else {
                Text(themeInfo.workshop?.isPublished == true
                     ? "不勾选则只保存到本地，不会更新创意工坊上的作品。"
                     : "不勾选则只保存到本地，不会上传到创意工坊。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var publishStateSummary: String {
        if !steamStatus.isAvailable { return L("需要 Steam") }
        if publishIntent, publishDestination == .updateCurrent {
            return effectiveExistingPublishedID.map { LF("将更新当前作品 #%@", String($0)) } ?? L("当前作品未关联")
        }
        if publishIntent, publishDestination == .updateOther {
            return selectedExistingPublishedID.map { LF("将更新作品 #%@", String($0)) } ?? L("选择要更新的作品")
        }
        if themeInfo.workshop?.isPublished == true {
            if !isPublishedByMe { return L("来自其他作者的工坊作品") }
            return LF("已发布 · 线上 %@", lastPublishedVersion.map { "v\($0)" } ?? L("未知版本"))
        }
        return L("尚未发布")
    }

    @ViewBuilder
    private var publishContent: some View {
        switch phase {
        case .editing:
            editingPublishContent
        case .publishing:
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: progress?.fraction)
                    .progressViewStyle(.linear)
                Text(progress?.stage.localizedDescription ?? "正在准备…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("发布过程中请不要关闭窗口。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .done:
            doneContent
        }
    }

    private var editingPublishContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !steamStatus.isAvailable {
                noticeBox("需要 Steam",
                          detail: "请先启动 Steam 并登录，再从 Steam 启动本应用。",
                          color: .orange)
            }

            if needsOwnershipDisclaimer {
                noticeBox("发布前请确认授权",
                          detail: "这个鼠标指针带有别人的创意工坊信息。发布会**新建**一个作品，不会修改原作者的条目；未经原作者授权发布可能被投诉，并可能导致创意工坊账号受限；相关责任由发布者承担，与本 App 无关。",
                          color: .orange) {
                    Toggle("我确认拥有该内容的发布授权", isOn: $ownershipConfirmed)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                }
            }

            if needsLegalAgreement {
                noticeBox("需要先在 Steam 同意创意工坊法律协议",
                          detail: "这是 Steam 的要求，只需同意一次；已填内容不会丢失。",
                          color: .orange) {
                    Button("打开协议页面") {
                        if let url = URL(string: "https://steamcommunity.com/sharedfiles/workshoplegalagreement") {
                            ExternalLinkGuard.requestOpen(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            labeledField("发布方式") {
                Picker("", selection: $publishDestination) {
                    if linkedPublishedFileID != nil {
                        // 已关联自己的作品时，更新是常态，排在新建前面
                        Text("更新当前作品").tag(PublishDestination.updateCurrent)
                        Text("更新其他作品").tag(PublishDestination.updateOther)
                        Text("新建作品").tag(PublishDestination.newItem)
                    } else {
                        Text("新建作品").tag(PublishDestination.newItem)
                        Text("更新其他作品").tag(PublishDestination.updateOther)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            switch publishDestination {
            case .updateCurrent:
                currentWorkPicker
            case .updateOther:
                updateOtherPicker
            case .newItem:
                Text(newItemDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            labeledField("可见性") {
                Picker("", selection: $visibility) {
                    Text("公开").tag("public")
                    Text("仅好友").tag("friends")
                    Text("私有").tag("private")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            labeledField("更新说明（可选，仅本次发布使用）") {
                TextField("例如：修复了忙碌鼠标指针闪烁", text: $updateNotes)
                    .textFieldStyle(.roundedBorder)
            }

            if let errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    if let id = failedPublishedFileID {
                        HStack(spacing: 10) {
                            Link("在浏览器中打开该作品",
                                 destination: Self.workshopItemURL(id))
                                .font(.caption)
                            Text("内容还没传上去。处理后重新点「发布 / 更新」即可补上，不会重复新建作品。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

        }
    }

    /// 当前问答推导出的许可证摘要
    private var licenseSummaryBox: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: draftLicense.systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(LF("将使用：%@", draftLicense.title))
                    .font(.caption)
                    .fontWeight(.medium)
                Text(draftLicense.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = draftLicense.url {
                    Link("查看许可证全文", destination: url)
                        .font(.caption)
                }
            }
        }
    }

    /// 「新建作品」下面的说明
    private var newItemDescription: String {
        if themeInfo.workshop?.isPublished == true, !isPublishedByMe {
            return L("将作为新作品发布：在创意工坊新建一个条目，不会修改原作者的条目。")
        }
        return L("将作为新作品发布：在创意工坊新建一个条目，与已有作品互不影响。")
    }

    /// 更新当前作品：不需要选列表，直接展示当前关联的作品
    @ViewBuilder
    private var currentWorkPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let id = linkedPublishedFileID {
                let option = existingItemOptions.first(where: { $0.id == id })
                HStack(spacing: 10) {
                    workThumbnail(option?.previewURL)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(option?.title ?? "当前关联作品")
                            .font(.callout)
                        Text(LF("工坊作品 ID：%@", "\(id)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("刷新") {
                        Task { await loadMyPublishedItems(force: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                onlineVersionSummary
            } else {
                Text("当前项目还没有关联的线上作品。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let myItemsError {
                Text(myItemsError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var onlineVersionSummary: some View {
        if isResolvingOnlineVersion {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在确认线上版本…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let online = comparisonPublishedVersion {
            Text(LF("本次将更新版本至 v%@（线上 v%@）", resolvedPublishVersion, online))
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else if effectiveExistingPublishedID != nil {
            Text(LF("无法确认线上版本，本次将直接使用你填写的 v%@ 作为新版本。", draftVersion))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func workThumbnail(_ url: URL?) -> some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    case .failure:
                        Color.primary.opacity(0.06).overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                    default:
                        ZStack { Color.primary.opacity(0.05); ProgressView().controlSize(.small) }
                    }
                }
            } else {
                Color.primary.opacity(0.05).overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var updateOtherPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoadingMyItems {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在获取你已发布的工坊作品…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !existingItemOptions.isEmpty {
                HStack {
                    Text("要更新的线上作品")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新") {
                        Task { await loadMyPublishedItems(force: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(existingItemOptions, id: \.id) { option in
                            existingItemCard(option)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 158)

                if let id = selectedExistingPublishedID {
                    Text(LF("将更新创意工坊作品 ID：%@", "\(id)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                onlineVersionSummary
            } else {
                noticeBox("还没有线上作品",
                          detail: "你的 Steam 账号还没有发布过创意工坊作品。请选择「新建作品」发布第一个作品。",
                          color: .orange)
                Button("刷新列表") {
                    Task { await loadMyPublishedItems(force: true) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if let myItemsError {
                Text(myItemsError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 线上作品卡片：封面 + 标题，点选作为更新目标
    private func existingItemCard(_ option: (id: UInt64, title: String, previewURL: URL?)) -> some View {
        let isSelected = selectedExistingPublishedID == option.id
        return Button {
            selectedExistingPublishedID = option.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if let url = option.previewURL {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().aspectRatio(contentMode: .fill)
                            case .failure:
                                thumbnailPlaceholder
                            default:
                                ZStack {
                                    Color.primary.opacity(0.05)
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                    } else {
                        thumbnailPlaceholder
                    }
                }
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(option.title)
                    .font(.caption2)
                    .lineLimit(2)
                    .frame(width: 96, alignment: .leading)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .padding(6)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08),
                                  lineWidth: isSelected ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
    }

    private var thumbnailPlaceholder: some View {
        ZStack {
            Color.primary.opacity(0.05)
            Image(systemName: "photo")
                .foregroundStyle(.secondary.opacity(0.5))
        }
    }

    private var doneContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L(result?.isNewItem == true ? "已发布到创意工坊" : "已更新创意工坊作品"),
                  systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
            if let result {
                Text(result.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if let url = result.webURL {
                        Button("在浏览器中打开作品页面") { ExternalLinkGuard.requestOpen(url) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Button("复制分享链接") {
                        if let url = result.webURL {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 10) {
            if phase == .done, let result {
                Button("查看工坊页面") {
                    onClose()
                    WorkshopDeepLink.openPublication(result.publishedFileID, openWindow: openWindow)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            if savedFlash {
                Label("已保存", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            Button("关闭") {
                if hasUnsavedChanges && phase == .editing {
                    showDiscardAlert = true
                } else {
                    onClose()
                }
            }
            .keyboardShortcut(.cancelAction)
            .disabled(phase == .publishing)

            Button("保存", action: saveDraft)
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(phase != .editing || !hasUnsavedChanges)

            if isNonSteamBuild {
                Button("发布至创意工坊") { showNonSteamAlert = true }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(isUpdating ? "更新创意工坊作品" : "发布至创意工坊") {
                    startPublish()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!publishIntent || !canPublish)
                .help(publishIntent
                      ? "保存当前项目信息并上传到创意工坊"
                      : "先勾选上方的「发布至创意工坊」")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// 保存草稿：只落盘，不关闭表单
    private func saveDraft() {
        guard saveProjectInfo() != nil else { return }
        savedFlash = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            savedFlash = false
        }
    }

    // MARK: - 组件

    /// 带灰色占位文字的输入框（系统默认占位色在深色下偏蓝，容易误导成已有内容）
    private func linkTextField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField("", text: text)
            .textFieldStyle(.roundedBorder)
            .overlay(alignment: .leading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                }
            }
    }

    /// 从剪贴板粘贴到一个文本框
    private func pasteButton(for binding: Binding<String>) -> some View {
        Button("粘贴") {
            guard let text = NSPasteboard.general.string(forType: .string) else { return }
            binding.wrappedValue = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        .controlSize(.small)
        .help("从剪贴板粘贴链接")
    }

    private func linkInvalid(_ raw: String) -> Bool {
        !ProjectLink.isValid(raw)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(L(text))
            .font(.headline)
    }

    private func labeledField<Content: View>(_ label: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L(label))
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder
    private func noticeBox(_ title: String,
                           detail: String,
                           color: Color,
                           @ViewBuilder actions: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title))
                .font(.callout)
                .fontWeight(.medium)
            Text(L(detail))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.1)))
    }

    // MARK: - 行为

    /// 拉取当前账号已发布的创意工坊作品，供「更新当前/其他作品」使用
    private func loadMyPublishedItems(force: Bool = false) async {
        guard steamStatus.isAvailable else { return }
        if isLoadingMyItems { return }
        if myItemsLoaded && !force { return }

        isLoadingMyItems = true
        myItemsError = nil
        do {
            let page = try await SteamWorkshop.shared.myPublishedItems(page: 1)
            myPublishedItems = page.items.filter { $0.isPublishedByCurrentUser }
            myItemsLoaded = true
            if publishDestination == .updateOther, selectedExistingPublishedID == nil {
                selectedExistingPublishedID = myPublishedItems
                    .first(where: { $0.id != linkedPublishedFileID })?.id
                    ?? myPublishedItems.first?.id
            }
            if publishDestination != .newItem, let id = effectiveExistingPublishedID {
                await resolveOnlineVersion(for: id)
            }
        } catch {
            myItemsError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoadingMyItems = false
    }

    /// 解析选中线上作品的线上版本：本地记录 → 线上描述 → 本地库其它副本
    private func resolveOnlineVersion(for id: UInt64) async {
        selectedOnlineVersion = nil

        if id == linkedPublishedFileID, let last = lastPublishedVersion, !last.isEmpty {
            selectedOnlineVersion = last
            return
        }
        if let item = myPublishedItems.first(where: { $0.id == id }) {
            // 优先读发布时写入的线上 key-value 标签
            if let version = item.keyValueTags["version"],
               !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                selectedOnlineVersion = version
                return
            }
            if let parsed = Self.versionFromDescription(item.description) {
                selectedOnlineVersion = parsed
                return
            }
        }

        isResolvingOnlineVersion = true
        let local = await Task.detached(priority: .userInitiated) {
            CursorLibraryService.shared.publishedVersion(forPublishedFileID: id)
        }.value
        guard selectedExistingPublishedID == id else { return }
        isResolvingOnlineVersion = false
        if let local, !local.isEmpty {
            selectedOnlineVersion = local
        }
    }

    private func loadDraft() {
        // 压缩包主题读取元数据会起 unzip 进程，不能在开窗时（主线程）直接做
        Task {
            let payload = await Task.detached(priority: .userInitiated) {
                let directory = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
                let info = CursorLibraryService.shared.loadThemeInfo(named: themeName, workingFolder: directory)
                let poster = CursorLibraryService.workshopPosterURL(info: info, folder: directory)
                return (info, poster)
            }.value
            await MainActor.run {
                savedPosterURL = payload.1
                customPosterURL = payload.1
                applyDraft(payload.0)
            }
        }
    }

    private func applyDraft(_ info: ThemeProject) {
        themeInfo = info
        draftName = info.name.isEmpty ? themeName : info.name
        draftDescription = info.description
        useSteamNickname = info.authorMode == .steam
        // Steam 模式下文本框显示昵称（禁用），自定义模式显示保存的名字
        if info.authorMode == .steam {
            draftAuthorCustom = steamNickname.isEmpty ? info.author : steamNickname
        } else {
            draftAuthorCustom = info.author.isEmpty ? info.authorCustom : info.author
        }
        draftTags = ThemeCategory.userTags(from: info.tags)
        draftLicense = info.license
        syncLicenseAnswers(from: info.license)
        draftAuthorURL = info.authorURL
        draftProjectURL = info.projectURL
        draftPosterBackground = info.posterBackground ?? PosterBackground()
        visibility = info.workshop?.visibility ?? "public"

        let authoredByMe = ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: info.workshop?.isPublished == true,
            ownerSteamID: info.workshop?.steamId.flatMap(UInt64.init),
            currentSteamID: steamStatus.steamID == 0 ? nil : steamStatus.steamID
        )

        // 发布方式默认值：本地关联的是自己发布的作品时，默认「更新当前作品」
        let destination: PublishDestination = authoredByMe && info.workshop?.isPublished == true
            ? .updateCurrent
            : .newItem
        publishDestination = destination
        selectedExistingPublishedID = nil
        selectedOnlineVersion = destination == .updateCurrent ? info.workshop?.lastPublishedVersion : nil
        if publishIntent, steamStatus.isAvailable {
            Task { await loadMyPublishedItems() }
        }

        // 只有从发布入口进来才预填「自动 +1」的建议版本；
        // 从项目信息入口进来时显示原版本，保存不会莫名把版本抬高。
        if entryMode == .publish {
            let authoredByMe = ThemeOriginClassifier.isAuthoredByCurrentUser(
                hasWorkshopInfo: info.workshop?.isPublished == true,
                ownerSteamID: info.workshop?.steamId.flatMap(UInt64.init),
                currentSteamID: steamStatus.steamID == 0 ? nil : steamStatus.steamID
            )
            draftVersion = ProjectVersion.suggestedPublishVersion(
                current: info.version,
                lastPublished: authoredByMe ? info.workshop?.lastPublishedVersion : nil
            )
        } else {
            draftVersion = info.version
        }

        // 基线用「刚填好的草稿」而不是磁盘上的 info：
        // 这样发布入口预填的建议版本不会被当成用户修改，打开时不会误报有改动。
        savedSnapshot = ProjectDraftSnapshot(composedProjectInfo())

        regeneratePreviews()
    }

    private func regeneratePreviews() {
        isGeneratingPreviews = true
        let background = draftPosterBackground
        Task {
            let payload = await Task.detached(priority: .userInitiated) {
                () -> (NSImage?, NSImage?, ThemeColorPalette) in
                let items = CursorLibraryService.shared.loadThemeCursors(named: themeName)
                let autoPalette = ThemeColorPalette.make(from: items)
                // 表单里展示 Steam 线上版本（不透明底）；App 内卡片用透明版
                return (SteamWorkshopPublisher.makePosterImage(from: items, opaque: true,
                                                               background: background),
                        SteamWorkshopPublisher.makeOverviewImage(from: items, opaque: true,
                                                                 background: background),
                        autoPalette)
            }.value
            await MainActor.run {
                generatedPoster = payload.0
                generatedOverview = payload.1
                autoBackgroundPalette = payload.2
                isGeneratingPreviews = false
            }
        }
    }

    /// 拖动滑块时防抖重绘预览
    private func schedulePreviewRegeneration() {
        previewRegenerateTask?.cancel()
        previewRegenerateTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            regeneratePreviews()
        }
    }

    private func beginTagBatchEditing() {
        // 逗号分隔：标签少时只占一行；标签多时编辑器自动换行
        tagBatchText = draftTags.joined(separator: "，")
        tagBatchEditing = true
        // 让输入框自动获得焦点
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            tagBatchFocused = true
        }
    }

    private func commitTagBatch() {
        draftTags = ThemeTagParser.split(tagBatchText)
        tagBatchEditing = false
    }

    private func addTag() {
        // 支持一次输入/粘贴多个标签（逗号、顿号、分号、换行、空格都能分隔）
        draftTags = ThemeTagParser.merge(existing: draftTags, adding: newTagText)
        newTagText = ""
    }

    private func pickCustomPoster() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .gif, .bmp, .tiff, .heic]
        panel.message = "选择作为创意工坊主图的图片"
        panel.prompt = "使用"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard NSImage(contentsOf: url) != nil else {
            imageErrorMessage = "无法读取这张图片，请换一张。"
            return
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int) ?? 0
        imageErrorMessage = size > SteamWorkshopPublisher.previewByteLimit
            ? "这张图较大（\(size / 1024) KB），上传时会自动压缩到 1 MB 以内。"
            : nil
        customPosterURL = url
    }

    /// 发布到工坊的描述：正文之后附上作者主页与项目宣传页链接
    private func publishDescription(from info: ThemeProject) -> String {
        var text = info.description.trimmingCharacters(in: .whitespacesAndNewlines)
        var footer: [String] = []
        if !info.authorURL.isEmpty { footer.append(LF("作者主页：%@", info.authorURL)) }
        if !info.projectURL.isEmpty { footer.append(LF("作品宣传页：%@", info.projectURL)) }
        // 版本号写进线上描述：更新任意已有作品时可以从线上反查线上版本，
        // Steam 本身没有存储应用版本号的字段。
        let version = info.version.trimmingCharacters(in: .whitespacesAndNewlines)
        if !version.isEmpty { footer.append(LF("MousePointer 版本：v%@", version)) }
        // 许可证也写进线上描述，方便工坊访客直接看到授权条款
        if let url = info.license.url {
            footer.append(LF("许可证：%@\n%@", info.license.title, url.absoluteString))
        } else {
            footer.append(LF("许可证：%@", info.license.title))
        }
        guard !footer.isEmpty else { return text }
        if !text.isEmpty { text += "\n\n" }
        return text + footer.joined(separator: "\n")
    }

    /// 从线上描述里解析版本号（新版本发布时写入了「MousePointer 版本：vX.Y.Z」）
    private static func versionFromDescription(_ text: String) -> String? {
        let patterns = [
            "(?i)MousePointer\\s*版本\\s*[：:]?\\s*v?([0-9]+(?:\\.[0-9]+)*)",
            "(?i)(?:版本|version)\\s*[：:]?\\s*v?([0-9]+(?:\\.[0-9]+)*)",
        ]
        let ns = text as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges > 1 else { continue }
            let value = ns.substring(with: match.range(at: 1))
            if !value.isEmpty { return value }
        }
        return nil
    }

    @discardableResult
    /// 把当前草稿组装成项目信息（不落盘）
    private func composedProjectInfo(tags: [String]? = nil) -> ThemeProject {
        let trimmedName = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let author: String
        let authorMode: AuthorMode
        if useSteamNickname {
            authorMode = .steam
            author = steamNickname.isEmpty ? themeInfo.author : steamNickname
        } else {
            authorMode = .custom
            author = draftAuthorCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let trimmedVersion = draftVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        return themeInfo.updatingProjectInfo(
            name: trimmedName.isEmpty ? themeName : trimmedName,
            author: author,
            description: draftDescription,
            version: trimmedVersion.isEmpty ? "1.0" : trimmedVersion,
            authorMode: authorMode,
            authorCustom: draftAuthorCustom,
            // 品类保留标签只在上传时合并，本地标签始终只存用户标签
            tags: ThemeCategory.userTags(from: tags ?? draftTags),
            authorURL: ProjectLink.normalized(draftAuthorURL),
            projectURL: ProjectLink.normalized(draftProjectURL),
            posterBackground: draftPosterBackground,
            license: draftLicense
        )
    }

    /// 输入框里还没提交的标签：快速添加框或批量编辑框
    private var pendingTags: [String] {
        if tagBatchEditing { return ThemeTagParser.split(tagBatchText) }
        guard !newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return draftTags
        }
        return ThemeTagParser.merge(existing: draftTags, adding: newTagText)
    }

    /// 当前草稿相对上次保存是否有修改（把还没提交的标签也算进去）
    private var hasUnsavedChanges: Bool {
        guard let savedSnapshot else { return false }
        return customPosterURL != savedPosterURL || ProjectDraftSnapshot(composedProjectInfo(tags: pendingTags)) != savedSnapshot
    }

    /// 把还没提交的标签（批量编辑框 / 快速添加框）落进 draftTags
    private func flushPendingTagInput() {
        if tagBatchEditing {
            draftTags = ThemeTagParser.split(tagBatchText)
            tagBatchEditing = false
            return
        }
        if !newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftTags = ThemeTagParser.merge(existing: draftTags, adding: newTagText)
            newTagText = ""
        }
    }

    @discardableResult
    private func saveProjectInfo() -> ThemeProject? {
        flushPendingTagInput()
        do {
            let info = try CursorLibraryService.shared.saveProjectDraft(
                composedProjectInfo(), for: themeName, folder: folder,
                posterChanged: customPosterURL != savedPosterURL, posterURL: customPosterURL)
            savedPosterURL = CursorLibraryService.workshopPosterURL(info: info, folder: folder)
            customPosterURL = savedPosterURL
            themeInfo = info
            savedSnapshot = ProjectDraftSnapshot(info)
            return info
        } catch {
            savedFlash = false
            draftSaveError = error.localizedDescription
            return nil
        }
    }

    private func startPublish() {
        // 更新时如果作者填的版本不高于线上，后台自动用线上版本的小版本 +1
        if isUpdating, let last = comparisonPublishedVersion {
            let typed = draftVersion.trimmingCharacters(in: .whitespacesAndNewlines)
            if AppVersion.compare(typed, last) <= 0 {
                draftVersion = ProjectVersion.bumpMinor(last, by: 1)
            }
        }
        let account = steamStatus.steamID
        guard let info = saveProjectInfo() else { return }
        phase = .publishing
        errorMessage = nil
        failedPublishedFileID = nil
        needsLegalAgreement = false
        progress = WorkshopPublishProgress(stage: .validating)

        let request = WorkshopPublishRequest(
            themeName: themeName,
            title: info.name,
            description: publishDescription(from: info),
            tags: ThemeCategory.mergedWorkshopTags(userTags: info.tags,
                                                  category: info.category),
            changeNote: updateNotes,
            existingPublishedFileID: isUpdating ? effectiveExistingPublishedID : nil,
            customPreviewImageURL: customPosterURL,
            posterBackground: info.posterBackground,
            visibility: visibility,
            version: info.version
        )

        Task {
            do {
                let published = try await SteamWorkshopPublisher.shared.publish(request) { update in
                    Task { @MainActor in progress = update }
                }
                await MainActor.run {
                    result = published
                    phase = .done
                    // 回读本地记录：发布成功会写入作品 ID 与线上字段
                    themeInfo = CursorLibraryService.shared.loadThemeInfo(named: themeName, workingFolder: folder)
                    if let last = themeInfo.workshop?.lastPublishedVersion {
                        draftVersion = last
                    }
                    savedSnapshot = ProjectDraftSnapshot(composedProjectInfo())
                    NotificationCenter.default.post(name: .themeContentDidChange,
                                                    object: nil,
                                                    userInfo: ["themeName": themeName])
                }
            } catch let error as WorkshopPublishError {
                await MainActor.run {
                    switch error {
                    case .legalAgreementRequired(let id):
                        failedPublishedFileID = id
                        needsLegalAgreement = true
                    case .itemCreatedButContentFailed(let id, _):
                        failedPublishedFileID = id
                    default:
                        failedPublishedFileID = nil
                    }
                    if request.existingPublishedFileID == nil, let id = failedPublishedFileID, id != 0 {
                        // 发布器已在创建时写入关联。表单仍持有旧草稿，须同步更新以免重试再创建。
                        let saved = CursorLibraryService.shared.loadThemeInfo(named: themeName, workingFolder: folder)
                        if saved.workshop?.publishedFileId == String(id) {
                            themeInfo.workshop = saved.workshop
                        } else {
                            themeInfo.recordWorkshopPublish(publishedFileId: String(id), steamId: String(account),
                                                            title: request.title)
                        }
                        publishDestination = .updateCurrent
                        selectedOnlineVersion = nil
                        savedSnapshot = ProjectDraftSnapshot(composedProjectInfo())
                        NotificationCenter.default.post(name: .themeContentDidChange, object: nil,
                                                        userInfo: ["themeName": themeName])
                    }
                    errorMessage = error.errorDescription
                    phase = .editing
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    phase = .editing
                }
            }
        }
    }
}

// MARK: - 标签流式布局

/// 简单换行排列的标签视图（标签少，不需要真正做到流式测量）
/// 次级操作按钮：细描边 + 强调色文字，禁用时变灰（与主按钮区分）
struct SecondaryActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    /// 日间用更深的蓝、夜间用接近白的蓝，避免高亮字压在灰底上晃眼；
    /// 描边仍用强调色，保留次级按钮的蓝色高亮感。
    private var labelColor: Color {
        guard isEnabled else { return .secondary }
        return colorScheme == .dark
            ? Color(red: 0.88, green: 0.93, blue: 1.0)
            : Color(red: 0.07, green: 0.28, blue: 0.62)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(labelColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(
                // 与系统「关闭」按钮的底色一致（实测约等于 primary 10% 叠加）
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isEnabled ? Color.accentColor.opacity(0.9)
                                      : Color.secondary.opacity(0.22),
                            lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.5)
    }
}

private struct FlowTagsView: View {
    let tags: [String]
    let onRemove: (String) -> Void

    var body: some View {
        FlowTagLayout(spacing: 6, lineSpacing: 6) {
            ForEach(tags, id: \.self) { tag in
                HStack(spacing: 4) {
                    Text(tag)
                        .font(.caption)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Button {
                        onRemove(tag)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            }
        }
    }
}

/// 标签胶囊的换行布局：放不下就换到下一行，不影响每颗胶囊自身的尺寸。
private struct FlowTagLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widestLine: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widestLine = max(widestLine, x - spacing)
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        widestLine = max(widestLine, max(0, x - spacing))
        return CGSize(width: proposal.width ?? widestLine,
                      height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
