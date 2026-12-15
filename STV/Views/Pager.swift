import SwiftUI

@MainActor
final class Pager: ObservableObject {
    /// Defensive ceiling so buggy plugins that keep returning `hasMore: true` cannot exhaust memory.
    private let maximumItems = 600
    @Published var items: [HGSeries] = []
    @Published var hasMore = true
    @Published var isLoading = false
    @Published var error: Error?
    @Published private(set) var page = HGPage(items: [], hasMore: true, nextOffset: 0)
    private var fetch: ((HGPage, [HGSeries]) async throws -> HGPage)?
    private var token = UUID()

    func reset(_ f: @escaping (HGPage, [HGSeries]) async throws -> HGPage) {
        fetch = f; items = []; hasMore = true; error = nil; isLoading = false
        page = HGPage(items: [], hasMore: true, nextOffset: 0); token = UUID()
        loadMore()
    }

    func loadMore() {
        guard let fetch, hasMore, !isLoading else { return }
        isLoading = true
        let t = token, prev = page, seen = items
        Task {
            do {
                let p = try await fetch(prev, seen)
                guard t == token else { return }
                var ids = Set(items.map(\.id))
                let fresh = p.items.filter { ids.insert($0.id).inserted }
                let room = max(0, maximumItems - items.count)
                items += fresh.prefix(room)
                page = p
                hasMore = p.hasMore && !p.items.isEmpty && items.count < maximumItems
                error = nil
            } catch {
                guard t == token else { return }
                self.error = error
            }
            if t == token { isLoading = false }
        }
    }
}
