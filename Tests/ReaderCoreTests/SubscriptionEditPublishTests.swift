import Foundation
import Observation
import SwiftData
import Testing
@testable import ReaderCore

/// #483: a subscription edit (folder rename, move, rename, add) updates the store in memory instead of reloading the whole library,
/// and leaves the same lists and counts a full reload gives.
@MainActor struct SubscriptionEditPublishTests {
    private struct State: Equatable {
        var articleIDs: [UUID], feedIDs: [UUID], feedTitles: [String], unreadCount: Int, starCount: Int
        var feedUnread: [UUID: Int], folderUnread: [String: Int], folders: [String: [UUID]], perFeed: [UUID: [UUID]], memberships: Int
    }

    private func state(_ store: ReaderStore) -> State {
        let folders = Set(store.feeds.map(\.folder)).union(store.folderUnreadCounts.keys)
        return State(articleIDs: store.articleIDs, feedIDs: store.feeds.map(\.id), feedTitles: store.feeds.map(\.title),
                     unreadCount: store.unreadCount, starCount: store.starCount,
                     feedUnread: store.feedUnreadCounts.filter { $0.value != 0 }, folderUnread: store.folderUnreadCounts.filter { $0.value != 0 },
                     folders: Dictionary(uniqueKeysWithValues: folders.map { ($0, store.folderArticleIDs(folder: $0, keeping: nil)) }).filter { !$0.value.isEmpty },
                     perFeed: Dictionary(uniqueKeysWithValues: store.feeds.map { ($0.id, store.visibleArticleIDs(feedID: $0.id, unreadOnly: false, keeping: nil)) }),
                     memberships: store.memberships.count)
    }

    /// The edit's result in memory equals a full reload of the saved library, and the edit kept the refresh's entry index,
    /// which a full reload drops.
    private func expectPublishedWithoutReload(_ store: ReaderStore, _ edit: () throws -> Void, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let index = EntryIndex(articles: store.articles, memberships: store.memberships)
        store.refreshEntryIndex = index
        try edit()
        #expect(store.refreshEntryIndex === index, "the edit reloaded the whole library", sourceLocation: sourceLocation)
        let published = state(store)
        try store.reload()
        #expect(published == state(store), sourceLocation: sourceLocation)
    }

    private func feed(_ path: String, title: String? = nil) throws -> ParsedFeed {
        let parsed = try FeedParser.parse(Data(FeedParserTests.rss.utf8), sourceURL: URL(string: "https://synthetic.example/" + path)!)
        guard let title else { return parsed }
        return ParsedFeed(title: title, sourceURL: parsed.sourceURL, entries: parsed.entries, skippedEntries: 0)
    }

    private func library(_ test: TestLibrary) throws -> ReaderStore { try populate(ReaderStore(url: test.url)) }

    private func populate(_ store: ReaderStore) throws -> ReaderStore {
        for (path, title, folder) in [("a", "b synthetic", "技術"), ("b", "A synthetic", "技術"), ("c", "合成", "趣味"), ("d", "Zed", "")] {
            try store.importFeed(feed(path, title: title), folder: folder)
        }
        let first = try #require(store.articles.first)
        try store.markDisplayed(articleID: first.id, at: .now)
        try store.setStar(articleID: store.articles[1].id, isStarred: true, at: .now)
        return store
    }

    @Test func renamingAFolderUpdatesItsListWithoutReloading() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let store = try library(test)
        try expectPublishedWithoutReload(store) { try store.renameFolder(from: "技術", to: "Tech") }
        try expectPublishedWithoutReload(store) { try store.renameFolder(from: "Tech", to: "趣味") }   // merges the folders
        try expectPublishedWithoutReload(store) { try store.renameFolder(from: "趣味", to: "") }      // to Unfiled
        #expect(store.feeds.allSatisfy { $0.folder.isEmpty })
    }

    @Test func movingSubscriptionsUpdatesTheFoldersWithoutReloading() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let store = try library(test)
        let ids = store.feeds.map(\.id)
        try expectPublishedWithoutReload(store) { try store.moveFeed(id: ids[0], toFolder: "新しい") }
        try expectPublishedWithoutReload(store) { _ = try store.moveFeeds(ids: [ids[1], ids[2]], toFolder: "趣味") }
        try expectPublishedWithoutReload(store) { _ = try store.moveFeeds(ids: ids, toFolder: "") }
    }

    @Test func renamingASubscriptionKeepsTheOrderOfAReload() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let store = try library(test)
        let zed = try #require(store.feeds.first { $0.title == "Zed" })
        try expectPublishedWithoutReload(store) { try store.updateSubscription(zed, title: "a first", folder: zed.folder) }
        try expectPublishedWithoutReload(store) { try store.updateSubscription(zed, title: "ゼッド", folder: zed.folder) }
    }

    @Test func addingASubscriptionPublishesItsArticlesWithoutReloading() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let store = try library(test)
        var added: Feed?
        try expectPublishedWithoutReload(store) { added = try store.importFeed(feed("e", title: "New"), folder: "技術") }
        let new = try #require(added)
        #expect(store.feeds.contains { $0.id == new.id } && !store.visibleArticleIDs(feedID: new.id, unreadOnly: false, keeping: nil).isEmpty)
        try expectPublishedWithoutReload(store) { try store.recordFetch(new, etag: "\"1\"", lastModified: nil, at: .now) }
        #expect(store.feed(id: new.id)?.etag == "\"1\"")
        // Subscribing again to an address finds the articles kept after unsubscribing (specification 3.5).
        let old = try #require(store.feeds.first { $0.title == "合成" })
        try store.unsubscribe(old)
        try expectPublishedWithoutReload(store) { try store.importFeed(feed("c"), folder: "趣味") }
    }

    @Test func subscriptionsWithTheSameNameKeepTheOrderOfAReload() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let store = try ReaderStore(url: test.url)
        let zulu = try store.importFeed(feed("z", title: "Zulu"))
        try store.importFeed(feed("y", title: "Alpha"))
        try expectPublishedWithoutReload(store) { try store.updateSubscription(zulu, title: "Alpha", folder: "") }
        try expectPublishedWithoutReload(store) { try store.importFeed(feed("x", title: "Alpha")) }
    }

    /// A failed save leaves the saved library in memory, for every edit; a retried add then gives what a reload gives.
    @Test func aFailedSaveOfAnEditLeavesTheSavedLibrary() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let schema = ReaderStore.schema
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration("Reader", schema: schema, url: test.url, cloudKitDatabase: .none)])
        var failSave = false
        let store = try populate(ReaderStore(container: container, saveHook: { if failSave { throw CocoaError(.fileWriteUnknown) } }))
        let saved = state(store), ids = store.feeds.map(\.id)
        let zed = try #require(store.feeds.first { $0.title == "Zed" })
        _ = store.visibleArticleIDs(feedID: nil, unreadOnly: false, keeping: nil)
        store.refreshEntryIndex = EntryIndex(articles: store.articles, memberships: store.memberships)
        failSave = true
        let edits: [(String, () throws -> Void)] = [
            ("renameFolder", { try store.renameFolder(from: "技術", to: "Tech") }),
            ("moveFeed", { try store.moveFeed(id: ids[0], toFolder: "新しい") }),
            ("moveFeeds", { _ = try store.moveFeeds(ids: ids, toFolder: "") }),
            ("updateSubscription", { try store.updateSubscription(zed, title: "a first", folder: "趣味") }),
            ("recordFetch", { try store.recordFetch(zed, etag: "\"x\"", lastModified: nil, at: .now) })
        ]
        for (name, edit) in edits {
            #expect(throws: (any Error).self, "\(name)") { try edit() }
            #expect(state(store) == saved, "\(name)")
        }
        #expect(store.feed(id: zed.id)?.etag == nil && store.feed(id: zed.id)?.title == "Zed")
        // The add last, with the refresh's index in use: its failed save drops the index, which then holds unsaved entries,
        // and the retry follows with nothing in between.
        let index = EntryIndex(articles: store.articles, memberships: store.memberships)
        store.refreshEntryIndex = index
        #expect(throws: (any Error).self) { _ = try store.importFeed(self.feed("e", title: "New"), folder: "技術") }
        #expect(state(store) == saved)
        #expect(store.refreshEntryIndex !== index)
        failSave = false
        let added = try store.importFeed(feed("e", title: "New"), folder: "技術")
        #expect(!store.visibleArticleIDs(feedID: added.id, unreadOnly: false, keeping: nil).isEmpty)
        #expect(store.articleIDs.count == Set(store.articleIDs).count)
        let published = state(store)
        try store.reload()
        #expect(published == state(store))
        #expect(try state(ReaderStore(url: test.url)) == published)
    }

    @Test func aFolderChangeNotifiesTheFolderListButNotTheOtherLists() throws {
        let test = try TestLibrary(); defer { test.cleanup() }
        let store = try library(test)
        let zed = try #require(store.feeds.first { $0.title == "Zed" })
        let folderChanges = Recorder<Bool>(), allChanges = Recorder<Bool>()
        withObservationTracking { _ = store.folderArticleIDs(folder: "技術", keeping: nil) } onChange: { folderChanges.add(true) }
        withObservationTracking { _ = store.visibleArticleIDs(feedID: nil, unreadOnly: false, keeping: nil) } onChange: { allChanges.add(true) }
        try store.moveFeed(id: zed.id, toFolder: "技術")
        #expect(folderChanges.values == [true])
        #expect(allChanges.values.isEmpty)
    }
}
