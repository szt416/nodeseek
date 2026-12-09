import SwiftUI
import Observation
import UIKit

@MainActor
@Observable
private final class NativePostDetailModel {
    private(set) var detail: PostDetail?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var challenge: ChallengeKind?
    private let service = NodeSeekService()

    func load(postID: String, page: Int = 1) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch try await service.loadPostDetail(postID: postID, page: page) {
            case .value(let loaded):
                detail = loaded
                challenge = nil
            case .challenge(let value):
                challenge = value
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearChallenge() { challenge = nil }
}

/// 帖子阅读布局为 SwiftUI；列表与详情数据仍由站点服务解析并分页。
struct NativePostDetailView: View {
    let post: PostSummary
    @State private var model = NativePostDetailModel()
    @State private var showingLogin = false
    @State private var showingFullDetail = false

    var body: some View {
        Group {
            if let detail = model.detail {
                detailContent(detail)
            } else if model.isLoading {
                ProgressView("正在加载帖子…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let message = model.errorMessage {
                ContentUnavailableView("暂时无法加载", systemImage: "wifi.exclamationmark", description: Text(message))
            } else {
                ContentUnavailableView("帖子不可用", systemImage: "text.bubble")
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(post.title.isEmpty ? "帖子详情" : post.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingFullDetail = true } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("完整功能：图片、回复、收藏和投票")
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: post.url) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("分享帖子")
            }
        }
        .task(id: post.id) { await model.load(postID: post.id) }
        .refreshable { await model.load(postID: post.id, page: model.detail?.page ?? 1) }
        .onChange(of: model.challenge != nil) { _, required in showingLogin = required }
        .sheet(isPresented: $showingFullDetail) {
            NativeFullDetailSheet(post: post)
        }
        .sheet(isPresented: $showingLogin, onDismiss: {
            model.clearChallenge()
            Task { await model.load(postID: post.id, page: model.detail?.page ?? 1) }
        }) {
            NativeLoginSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private func detailContent(_ detail: PostDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(detail.title.isEmpty ? post.title : detail.title)
                        .font(.app(basePointSize: 23, weight: .bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(detail.authorName.isEmpty ? post.authorName : detail.authorName)
                            .font(.app(basePointSize: 14, weight: .medium))
                        if !detail.authorBadgeTexts.isEmpty {
                            Text(detail.authorBadgeTexts.joined(separator: " · "))
                                .font(.app(basePointSize: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let metadata = detail.metadataText, !metadata.isEmpty {
                        Text(metadata)
                            .font(.app(basePointSize: 12))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Label("\(detail.comments.count)", systemImage: "bubble.right")
                        if let likes = detail.likeCount { Label("\(likes)", systemImage: "hand.thumbsup") }
                        if let level = detail.requiredReadingLevel { Label("Lv.\(level)", systemImage: "lock.open") }
                    }
                    .font(.app(basePointSize: 12))
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                NativeHTMLText(html: detail.contentHTML, baseURL: post.url)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("native-post-body")

                if let signature = detail.signatureHTML, !signature.isEmpty {
                    NativeHTMLText(html: signature, baseURL: post.url)
                        .font(.app(basePointSize: 13))
                        .foregroundStyle(.secondary)
                }

                if !detail.comments.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("评论 · \(detail.comments.count)")
                            .font(.app(basePointSize: 18, weight: .semibold))
                        ForEach(Array(detail.comments.enumerated()), id: \.element.id) { index, comment in
                            commentRow(comment, floor: index + 1)
                            if index != detail.comments.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                pagination(detail)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 32)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.visible)
    }

    private func commentRow(_ comment: Comment, floor: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(comment.authorName)
                    .font(.app(basePointSize: 13, weight: .semibold))
                if comment.isPoster { Text("楼主").font(.app(basePointSize: 11)).foregroundStyle(.secondary) }
                Spacer()
                Text(comment.floorText ?? "#\(floor)")
                    .font(.app(basePointSize: 12))
                    .foregroundStyle(.secondary)
            }
            if let date = comment.createdAtText, !date.isEmpty {
                Text(date).font(.app(basePointSize: 11)).foregroundStyle(.tertiary)
            }
            NativeHTMLText(html: comment.contentHTML, baseURL: post.url)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func pagination(_ detail: PostDetail) -> some View {
        HStack(spacing: 16) {
            if let previous = detail.pagination?.previousPage {
                Button("上一页") { Task { await model.load(postID: post.id, page: previous) } }
            }
            if let total = detail.totalPages {
                Text("第 \(detail.page) / \(total) 页")
                    .font(.app(basePointSize: 12)).foregroundStyle(.secondary)
            }
            if let next = detail.pagination?.nextPage {
                Button("下一页") { Task { await model.load(postID: post.id, page: next) } }
            }
            if model.isLoading { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .buttonStyle(.glass)
    }
}

/// 仅把现有站点 HTML 转成富文本，不承载页面导航或列表布局。
private struct NativeHTMLText: UIViewRepresentable {
    let html: String
    let baseURL: URL
    var font: Font = .app(basePointSize: 15)
    var foregroundStyle: Color = .primary

    func makeUIView(context: Context) -> NativeHTMLLabel {
        let label = NativeHTMLLabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.backgroundColor = .clear
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }

    func updateUIView(_ label: NativeHTMLLabel, context: Context) {
        let blocks = HTMLContentRenderer().render(fragment: html, baseURL: baseURL)
        let result = NSMutableAttributedString()
        for block in blocks {
            if case .text(let attributedText) = block, attributedText.length > 0 {
                if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
                result.append(attributedText)
            }
        }
        if result.length == 0 {
            let plain = html
                .replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>", with: "\n", options: .regularExpression)
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
            result.append(NSAttributedString(string: plain))
        }
        let mutable = NSMutableAttributedString(attributedString: result)
        if mutable.length > 0 {
            let resolved: UIColor = .label
            mutable.addAttributes([.foregroundColor: resolved], range: NSRange(location: 0, length: mutable.length))
        }
        label.attributedText = mutable
        label.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NativeHTMLLabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

private struct NativeFullDetailSheet: UIViewControllerRepresentable {
    let post: PostSummary
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: PostDetailRouter.createModule(post: post))
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

private final class NativeHTMLLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        guard bounds.width > 0 else { return super.intrinsicContentSize }
        return sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
    }
}

