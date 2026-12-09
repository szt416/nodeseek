import SwiftUI
import Observation
import UIKit

/// 多 Tab 布局的原生 SwiftUI 根界面。其余成熟业务页面通过 UIKit 容器逐步复用。
struct NativeMainTabView: View {
    let layoutSettings: AppNavigationLayoutSettings
    @State private var selection: MainTabItem = .home
    @State private var accountGeneration = 0
    @State private var configuredItems: [MainTabItem]

    init(layoutSettings: AppNavigationLayoutSettings = .shared) {
        self.layoutSettings = layoutSettings
        _configuredItems = State(initialValue: layoutSettings.tabItems)
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(configuredItems, id: \.self) { item in
                NavigationStack {
                    tabContent(for: item)
                }
                .tabItem { Label(item.title, systemImage: item.symbolName) }
                .tag(item)
            }
        }
        .tint(.primary)
        .id(accountGeneration)
        .onReceive(NotificationCenter.default.publisher(for: AppNavigationLayoutSettings.tabItemsDidChangeNotification)) { _ in
            configuredItems = layoutSettings.tabItems
            if !configuredItems.contains(selection) { selection = .home }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nodeSeekAccountSessionDidChange)) { _ in
            accountGeneration &+= 1
            configuredItems = layoutSettings.tabItems
            selection = .home
        }
    }

    @ViewBuilder
    private func tabContent(for item: MainTabItem) -> some View {
        if item == .home {
            NativePostListView()
        } else {
            LegacyTabContainer(item: item)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// 旧业务页只作为独立 Tab 内容复用；首页和详情均由 SwiftUI 实现。
private struct LegacyTabContainer: UIViewControllerRepresentable {
    let item: MainTabItem

    func makeUIViewController(context: Context) -> UINavigationController {
        let content: UIViewController
        switch item {
        case .home:
            content = PostListRouter.createModule(layout: .tabs)
        case .notification:
            content = NotificationViewController()
        case .me:
            content = MeViewController()
        case .probe:
            content = ProbeMonitorViewController()
        case .mail:
            content = SeekMailHomeViewController()
        case .search:
            content = SearchViewController()
        case .recent:
            let controller = RecentVisitedPostsViewController(visitedStore: VisitedPostStore.shared)
            controller.reloadsOnAppear = true
            controller.onSelectRecord = { [weak controller] record in
                let post = PostListRouter.postSummary(from: record)
                controller?.navigationController?.pushViewController(
                    PostDetailRouter.createModule(post: post), animated: true
                )
            }
            content = controller
        case .hot:
            let controller = HotListViewController()
            controller.onSelectPost = { [weak controller] post in
                controller?.navigationController?.pushViewController(
                    PostDetailRouter.createModule(post: post), animated: true
                )
            }
            content = controller
        case .discussions:
            let controller = UserDiscussionsViewController(title: item.title)
            controller.onSelectPost = { [weak controller] post, page, anchorID in
                controller?.navigationController?.pushViewController(
                    PostDetailRouter.createModule(post: post, page: page, initialAnchorID: anchorID), animated: true
                )
            }
            content = controller
        case .collections:
            let controller = UserCollectionsViewController(title: item.title)
            controller.onSelectPost = { [weak controller] post, page, anchorID in
                controller?.navigationController?.pushViewController(
                    PostDetailRouter.createModule(post: post, page: page, initialAnchorID: anchorID), animated: true
                )
            }
            content = controller
        case .comments:
            let controller = UserCommentsViewController(title: item.title)
            controller.onSelectPost = { [weak controller] post, page, anchorID in
                controller?.navigationController?.pushViewController(
                    PostDetailRouter.createModule(post: post, page: page, initialAnchorID: anchorID), animated: true
                )
            }
            content = controller
        }
        let navigation = UINavigationController(rootViewController: content)
        if content is HidesOuterNavigationBar { navigation.setNavigationBarHidden(true, animated: false) }
        return navigation
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

@MainActor
@Observable
private final class NativePostListModel {
    private(set) var posts: [PostSummary] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var challenge: ChallengeKind?
    var category: PostListCategoryItem = .all
    var page = 1
    var sortMode: PostListSortMode = PostListSortPreferenceStore.shared.sortMode
    private var requestGeneration = 0
    private let service = NodeSeekService()

    func load(reset: Bool = false) async {
        guard !isLoading || reset else { return }
        if reset {
            requestGeneration += 1
            page = 1
            posts = []
            errorMessage = nil
            challenge = nil
        }
        let generation = requestGeneration
        isLoading = true
        defer {
            if generation == requestGeneration { isLoading = false }
        }
        do {
            switch try await service.loadPostList(page: page, category: category, sortMode: sortMode) {
            case .value(let result):
                guard generation == requestGeneration else { return }
                if page == 1 { posts = result } else { posts.append(contentsOf: result) }
                if !result.isEmpty { page += 1 }
            case .challenge(let value):
                guard generation == requestGeneration else { return }
                challenge = value
            }
        } catch is CancellationError {
            return
        } catch {
            if generation == requestGeneration { errorMessage = error.localizedDescription }
        }
    }

    func clearChallenge() { challenge = nil }

    func select(_ next: PostListCategoryItem) {
        guard category != next else { return }
        category = next
        Task { await load(reset: true) }
    }

    func toggleSort() {
        sortMode = sortMode.toggled
        PostListSortPreferenceStore.shared.sortMode = sortMode
        Task { await load(reset: true) }
    }
}

struct NativePostListView: View {
    @State private var model = NativePostListModel()
    @State private var visibleCategories = PostCategoryPreferenceStore.shared.visibleCategoryItems
    @State private var showingLogin = false
    @State private var showingSettings = false

    var body: some View {
        VStack(spacing: 0) {
            categoryPicker
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(Array(model.posts.enumerated()), id: \.element.id) { index, post in
                        NavigationLink(value: post.id) {
                            NativePostRow(post: post)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if index >= model.posts.count - 3 {
                                Task { await model.load() }
                            }
                        }
                    }
                    if model.isLoading {
                        ProgressView().padding(.vertical, 20)
                    } else if let error = model.errorMessage {
                        ContentUnavailableView("加载失败", systemImage: "wifi.exclamationmark", description: Text(error))
                        Button("重试") { Task { await model.load(reset: model.posts.isEmpty) } }
                    } else if model.posts.isEmpty && model.challenge == nil {
                        ContentUnavailableView("暂无帖子", systemImage: "text.bubble")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 22)
            }
            .refreshable { await model.load(reset: true) }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("NodeSeek")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: model.toggleSort) {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("排序：\(model.sortMode.accessibilityTitle)")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("设置")
            }
        }
        .navigationDestination(for: String.self) { id in
            if let post = model.posts.first(where: { $0.id == id }) {
                NativePostDetailView(post: post)
            } else {
                ContentUnavailableView("帖子不可用", systemImage: "text.bubble")
            }
        }
        .task { await model.load() }
        .onReceive(NotificationCenter.default.publisher(for: PostCategoryPreferenceStore.didChangeNotification)) { _ in
            visibleCategories = PostCategoryPreferenceStore.shared.visibleCategoryItems
            if !visibleCategories.contains(model.category) { model.select(visibleCategories.first ?? .all) }
        }
        .onChange(of: model.challenge != nil) { _, required in
            showingLogin = required
        }
        .sheet(isPresented: $showingSettings) {
            NativeSettingsSheet()
        }
        .sheet(isPresented: $showingLogin, onDismiss: {
            model.clearChallenge()
            Task { await model.load(reset: true) }
        }) {
            NativeLoginSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(visibleCategories, id: \.self) { category in
                    Button { model.select(category) } label: {
                        Text(category.title)
                            .font(.app(basePointSize: 14, weight: model.category == category ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .foregroundStyle(model.category == category ? Color.primary : Color.secondary)
                            .background {
                                if model.category == category {
                                    Capsule().fill(Color.primary.opacity(0.09))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityAddTraits(model.category == category ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color(uiColor: .separator).opacity(0.35)).frame(height: 0.5) }
    }

}

private struct NativePostRow: View {
    let post: PostSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                NativePostAvatarView(post: post)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(post.authorName.isEmpty ? "NodeSeek 用户" : post.authorName)
                    .font(.app(basePointSize: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let node = post.nodeName, !node.isEmpty {
                    Text(node)
                        .font(.app(basePointSize: 17, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.72))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: 8) {
                if post.isPinned { Image(systemName: "pin.fill").foregroundStyle(.orange) }
                if post.isLocked { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                Text(post.title)
                    .font(.app(basePointSize: 23, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }

            HStack(spacing: 16) {
                Label("\(post.replyCount)", systemImage: "bubble.left")
                if let activity = post.lastActivityText, !activity.isEmpty {
                    Text(activity)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Label("\(post.viewCount)", systemImage: "eye")
            }
            .font(.app(basePointSize: 15))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.72), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

private struct NativePostAvatarView: UIViewRepresentable {
    let post: PostSummary

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 14
        imageView.backgroundColor = .secondarySystemBackground
        return imageView
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateUIView(_ imageView: UIImageView, context: Context) {
        let requestKey = "\(post.id)|\(post.avatarURL?.absoluteString ?? "")"
        guard context.coordinator.requestKey != requestKey else { return }
        context.coordinator.requestKey = requestKey
        AvatarImageLoader.shared.loadAvatar(into: imageView, postID: post.id, avatarURL: post.avatarURL)
    }

    static func dismantleUIView(_ imageView: UIImageView, coordinator: Coordinator) {
        AvatarImageLoader.shared.cancel(on: imageView)
    }

    final class Coordinator {
        var requestKey: String?
    }
}

private struct NativeSettingsSheet: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: SettingsViewController())
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

struct NativeLoginSheet: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: LoginWebViewController())
    }
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

