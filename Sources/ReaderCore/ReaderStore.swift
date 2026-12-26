import Foundation
import Observation
import SwiftData

@Observable @MainActor public final class ReaderStore {
    public private(set) var articles: [Article] = []
    public private(set) var feeds: [Feed] = []
    public private(set) var contentRevision = 0
    /// Changes when subscriptions change folders without a reload (#483): a folder's list is read again, the other lists are not rebuilt.
    public private(set) var folderRevision = 0
    /// Changes after a read mark saved through a small context: the shown article took the values by a refetch, which does not notify it.
    public private(set) var readRevision = 0
    public private(set) var settings: ReaderSettings?
    public var retentionDays: Int { settings?.retentionDays ?? 30 }
    public private(set) var memberships: [FeedMembership] = []
    public private(set) var notes: [Note] = []
    public private(set) var starCount = 0
    @ObservationIgnored var starredIDs: Set<UUID> = []
    @ObservationIgnored private var articleIndex: [UUID: Article] = [:]
    /// The title and summary of each article, for the list filter (`filteredIDs`). Dropped on each reload.
    @ObservationIgnored var searchTexts: [UUID: String] = [:]
    @ObservationIgnored private var feedIndex: [UUID: Feed] = [:]
    /// The key each article is ordered by (`orderKey`), so a refresh can place rows without reading every model again.
    @ObservationIgnored private var orderKeys: [UUID: OrderKey] = [:]
    @ObservationIgnored var refreshEntryIndex: EntryIndex?
    @ObservationIgnored private var articleFeeds: [UUID: Set<UUID>] = [:]
    public private(set) var articleIDs: [UUID] = []
    @ObservationIgnored private var feedArticleIDs: [UUID: [UUID]] = [:]
    @ObservationIgnored var folderIndex: [String: [UUID]] = [:]
    public private(set) var folderUnreadCounts: [String: Int] = [:]
    @ObservationIgnored private var unreadIDs: Set<UUID> = []
    public private(set) var unreadCount = 0
    public private(set) var feedUnreadCounts: [UUID: Int] = [:]
    @ObservationIgnored let container: ModelContainer
    @ObservationIgnored var context: ModelContext
    @ObservationIgnored var noteContext: ModelContext
    @ObservationIgnored private var saveHook: (() throws -> Void)?
    @ObservationIgnored private var reloadHook: (() throws -> Void)?
    @ObservationIgnored private var needsReload = false

    public static var schema: Schema { Schema(versionedSchema: ReaderSchemaV1.self) }

    public convenience init(url: URL, seedDemo: Bool = false, now: Date = .now) throws {
        let schema = Self.schema
        let configuration = ModelConfiguration("Reader", schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: ReaderMigrationPlan.self, configurations: [configuration])
        try self.init(container: container, seedDemo: seedDemo, now: now)
    }

    init(container: ModelContainer, seedDemo: Bool = false, now: Date = .now,
         saveHook: (() throws -> Void)? = nil, reloadHook: (() throws -> Void)? = nil) throws {
        self.container = container
        context = ModelContext(container)
        context.autosaveEnabled = false
        noteContext = ModelContext(container)
        noteContext.autosaveEnabled = false
        if try context.fetchCount(FetchDescriptor<ReaderSettings>()) == 0 {
            context.insert(ReaderSettings()); try context.save()
        }
        try keepOnlyOneNote(at: now)
        if seedDemo { try seedIfEmpty(now: now) }
        else { try reload() }
        try separateSharedArticles()
        try purgeExpired(at: now)
        self.saveHook = saveHook
        self.reloadHook = reloadHook
    }

    public func seedIfEmpty(now: Date = .now) throws {
        try reloadIfNeeded()
        if try context.fetchCount(FetchDescriptor<Article>()) == 0 {
            DemoLibrary.insert(into: context, at: now)
            try save()
        }
        try reload()
    }

    func reload() throws {
        needsReload = true
        refreshEntryIndex = nil
        try reloadHook?()
        contentRevision += 1
        settings = try context.fetch(FetchDescriptor<ReaderSettings>()).first
        articles = try context.fetch(FetchDescriptor<Article>(sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]))
        orderKeys = Dictionary(uniqueKeysWithValues: articles.map { ($0.id, Self.orderKey($0)) })
        if articles.contains(where: { orderKeys[$0.id]?.date != $0.publishedAt }) {
            // Only a future publication time moves; equal keys keep the fetched order.
            articles = articles.enumerated().sorted {
                let a = orderKeys[$0.element.id, default: .least], b = orderKeys[$1.element.id, default: .least]
                return a == b ? $0.offset < $1.offset : a > b
            }.map(\.element)
        }
        feeds = try context.fetch(FetchDescriptor<Feed>()).sorted(by: Self.subscriptionOrder)
        memberships = try context.fetch(FetchDescriptor<FeedMembership>())
        // Ties on the timestamp break by a stable key, so equal times never reorder between launches.
        notes = try noteContext.fetch(FetchDescriptor<Note>()).sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt
        }
        articleIndex = Dictionary(uniqueKeysWithValues: articles.map { ($0.id, $0) })
        searchTexts = [:]
        feedIndex = Dictionary(uniqueKeysWithValues: feeds.map { ($0.id, $0) })
        var feedArticles: [UUID: [Article]] = [:]
        articleFeeds = [:]
        for membership in memberships { articleFeeds[membership.articleID, default: []].insert(membership.feedID) }
        for article in articles {
            for feedID in articleFeeds[article.id] ?? [] { feedArticles[feedID, default: []].append(article) }
        }
        articleIDs = articles.map(\.id)
        feedArticleIDs = feedArticles.mapValues { $0.map(\.id) }
        folderIndex = [:]
        for article in articles {
            let folders = Set((articleFeeds[article.id] ?? []).compactMap { feedIndex[$0]?.folder })
            for folder in folders { folderIndex[folder, default: []].append(article.id) }
        }
        refreshUnreadCounts()
        refreshStarIndex()
        needsReload = false
    }

    /// Before decision 0067 one article could belong to several subscriptions. It stays in its own subscription (`Article.feedID`, or
    /// the first remaining one when that subscription is gone), with its reading history and Star; the other subscriptions lose the
    /// membership and get an article of their own at their next refresh. Every article in a subscription gets the new identity. A failed
    /// save fails the open, as `keepOnlyOneNote` does. An article no subscription has keeps its earlier identity: its address is unknown.
    private func separateSharedArticles() throws {
        var changed = false
        for (articleID, group) in Dictionary(grouping: memberships, by: \.articleID) {
            guard let article = articleIndex[articleID] else { continue }
            let sorted = group.sorted { $0.key < $1.key }
            let kept = sorted.first { $0.feedID == article.feedID } ?? sorted[0]
            if article.feedID != kept.feedID { article.feedID = kept.feedID; changed = true }
            for membership in sorted where membership !== kept { context.delete(membership); changed = true }
            // An earlier identity (the link alone, or the address and source ID) gets the new form while the address is known, so the
            // article is found again after unsubscribing and subscribing to the same address, refreshed or not.
            if let address = feedIndex[kept.feedID]?.sourceURL, article.identityKey?.hasPrefix(address + " ") != true {
                article.identityKey = Self.identity(feedAddress: address, link: article.originalURL, sourceID: kept.sourceID); changed = true
            }
        }
        guard changed else { return }
        do { try context.save() } catch { rollback(); throw error }
        try reload()
    }

    /// Publish only saved changes. Full reloads invalidate the lookup cache, including after a failed save or publication.
    func publishRefresh(index: EntryIndex?, titlesChanged: Bool) throws {
        needsReload = true
        try reloadHook?()
        defer { needsReload = false }
        guard let index else { return } // A 304 changes fetch metadata only.
        let previousFeeds = Dictionary(uniqueKeysWithValues: index.changedArticles.keys.map { ($0, articleFeeds[$0] ?? []) })
        memberships.append(contentsOf: index.newMemberships)
        for membership in index.newMemberships {
            articleFeeds[membership.articleID, default: []].insert(membership.feedID)
        }
        var reordered: [UUID] = []
        var feedUpdates: [UUID: [UUID]] = [:], folderUpdates: [String: [UUID]] = [:]
        for (id, article) in index.changedArticles {
            let isNew = articleIndex[id] == nil
            let key = Self.orderKey(article)
            let moved = isNew || orderKeys[id] != key
            orderKeys[id] = key
            articleIndex[id] = article
            searchTexts[id] = nil
            if moved { reordered.append(id) }
            if isNew {
                if !article.isRead { unreadIDs.insert(id); unreadCount += 1 }
                if article.starredAt != nil { starredIDs.insert(id); starCount += 1 }
            }
            let oldFeeds = previousFeeds[id] ?? []
            let oldFolders = Set(oldFeeds.compactMap { feedIndex[$0]?.folder })
            let currentFeeds = articleFeeds[id] ?? []
            let currentFolders = Set(currentFeeds.compactMap { feedIndex[$0]?.folder })
            for feedID in currentFeeds {
                let joined = !oldFeeds.contains(feedID)
                if moved || joined { feedUpdates[feedID, default: []].append(id) }
                if joined { feedUnreadCounts[feedID, default: 0] += article.isRead ? 0 : 1 }
            }
            for folder in currentFolders {
                let joined = !oldFolders.contains(folder)
                if moved || joined { folderUpdates[folder, default: []].append(id) }
                if joined { folderUnreadCounts[folder, default: 0] += article.isRead ? 0 : 1 }
            }
        }
        if !reordered.isEmpty {
            articleIDs = orderedIDs(articleIDs, updating: reordered)
            articles = articleIDs.compactMap { articleIndex[$0] }
        }
        for (feedID, ids) in feedUpdates { feedArticleIDs[feedID] = orderedIDs(feedArticleIDs[feedID] ?? [], updating: ids) }
        for (folder, ids) in folderUpdates { folderIndex[folder] = orderedIDs(folderIndex[folder] ?? [], updating: ids) }
        if titlesChanged { feeds.sort(by: Self.subscriptionOrder) }
        if !index.changedArticles.isEmpty { contentRevision += 1 }
        index.clearChanges()
    }

    /// Both lists are already ordered apart from the affected IDs; compare cached dates, without reading every SwiftData model again.
    private func orderedIDs(_ ids: [UUID], updating: [UUID]) -> [UUID] {
        let changed = Set(updating)
        let kept = ids.filter { !changed.contains($0) }
        let added = updating.sorted { orderKeys[$0, default: .least] > orderKeys[$1, default: .least] }
        var result: [UUID] = []
        result.reserveCapacity(kept.count + added.count)
        var i = 0, j = 0
        while i < kept.count && j < added.count {
            if orderKeys[kept[i], default: .least] >= orderKeys[added[j], default: .least] {
                result.append(kept[i]); i += 1
            } else { result.append(added[j]); j += 1 }
        }
        result.append(contentsOf: kept[i...]); result.append(contentsOf: added[j...])
        return result
    }

    /// Newest first by `date`: the publication time, or the first receipt when the feed dates the article later than that
    /// (specification 3.0, #464). Articles with the same `date` (future ones received together) follow the publication time,
    /// at launch and on refresh alike. Only the order uses it; the list and the article show the feed's time.
    struct OrderKey: Comparable {
        static let least = OrderKey(date: .distantPast, publishedAt: .distantPast)
        let date: Date, publishedAt: Date
        static func < (a: OrderKey, b: OrderKey) -> Bool { (a.date, a.publishedAt) < (b.date, b.publishedAt) }
    }

    static func orderKey(_ article: Article) -> OrderKey {
        OrderKey(date: min(article.publishedAt, article.firstReceivedAt), publishedAt: article.publishedAt)
    }

    func reloadIfNeeded() throws {
        if needsReload { try reload() }
    }

    func refreshStarIndex() {
        starredIDs = Set(articles.filter { $0.starredAt != nil }.map(\.id))
        starCount = starredIDs.count
    }

    public func article(id: UUID) -> Article? { articleIndex[id] }
    public func feed(id: UUID) -> Feed? { feedIndex[id] }
    public func visibleArticleIDs(feedID: UUID?, unreadOnly: Bool, keeping: UUID?) -> [UUID] {
        // Observe one array/count rather than registering every SwiftData Article.id getter.
        _ = contentRevision
        let all = articleIDs
        let values = feedID.map { feedArticleIDs[$0] ?? [] } ?? all
        guard unreadOnly else { return values }
        _ = unreadCount
        return values.filter { unreadIDs.contains($0) || $0 == keeping }
    }
    private func refreshUnreadCounts() {
        unreadCount = articles.filter { !$0.isRead }.count
        unreadIDs = Set(articles.filter { !$0.isRead }.map(\.id))
        feedUnreadCounts = feedArticleIDs.mapValues { $0.filter { unreadIDs.contains($0) }.count }
        folderUnreadCounts = folderIndex.mapValues { $0.filter { unreadIDs.contains($0) }.count }
    }
    private func updateUnreadCounts(_ article: Article, wasRead: Bool) {
        guard article.isRead != wasRead else { return }
        let delta = article.isRead ? -1 : 1
        unreadCount += delta
        if article.isRead { unreadIDs.remove(article.id) } else { unreadIDs.insert(article.id) }
        for id in articleFeeds[article.id] ?? [] { feedUnreadCounts[id, default: 0] += delta }
        let folders = Set((articleFeeds[article.id] ?? []).compactMap { feedIndex[$0]?.folder })
        for folder in folders { folderUnreadCounts[folder, default: 0] += delta }
    }

    /// Whether a subscription with this address exists (the stored form lower-cases the host).
    public func isSubscribed(to url: URL) -> Bool {
        guard let address = ArticleURL.validated(url.absoluteString)?.absoluteString else { return false }
        return feeds.contains { $0.sourceURL == address }
    }

    @discardableResult public func importFeed(_ parsed: ParsedFeed, receivedAt: Date = .now, folder: String? = nil) throws -> Feed {
        try reloadIfNeeded()
        if refreshEntryIndex == nil { refreshEntryIndex = EntryIndex(articles: articles, memberships: memberships) }
        let index = refreshEntryIndex!
        let known = feeds.first { $0.sourceURL == parsed.sourceURL.absoluteString }, folderBefore = known?.folder
        do {
            let feed = try merge(parsed, receivedAt: receivedAt, folder: folder, index: index)
            try save()
            // Saved: the feed and what it changed are published as a refresh publishes them, without reloading the library (#483).
            if feedIndex[feed.id] == nil { feeds.append(feed); feedIndex[feed.id] = feed }
            try refetch(feedIDs: [], index: index)
            try publishRefresh(index: index, titlesChanged: true)
            if let known, known.folder != folderBefore { publishSubscriptionChange(titlesChanged: false) }
            return feed
        } catch { rollback(); throw error }
    }

    /// Subscriptions by name, then by ID between equal names: a reload and an edit in memory give the same order (#483).
    static func subscriptionOrder(_ a: Feed, _ b: Feed) -> Bool {
        switch SortDescriptor(\Feed.title).compare(a, b) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: a.id.uuidString < b.id.uuidString
        }
    }

    /// After a saved change of subscriptions' folders or titles (#483): the folder lists, their unread counts and the order of the
    /// subscriptions are rebuilt from memory. No article changed, so the other lists and indexes stay, and only folder lists are notified.
    func publishSubscriptionChange(titlesChanged: Bool) {
        if titlesChanged { feeds.sort(by: Self.subscriptionOrder) }
        let folderOf = Dictionary(uniqueKeysWithValues: feeds.map { ($0.id, $0.folder) })
        var index: [String: [UUID]] = [:]
        for id in articleIDs {
            guard let feedIDs = articleFeeds[id] else { continue }
            for folder in Set(feedIDs.compactMap { folderOf[$0] }) { index[folder, default: []].append(id) }
        }
        folderIndex = index
        folderUnreadCounts = index.mapValues { $0.filter { unreadIDs.contains($0) }.count }
        folderRevision += 1
    }

    /// Adds or updates the feed and its entries in `target` (the library context unless given), without saving. `stored` is the feed's model in
    /// `target`; without it the feed is found by address in the library, or made. The feeds of one refresh batch share `index` and `models`.
    func merge(_ parsed: ParsedFeed, receivedAt: Date, folder: String?, index: EntryIndex, into target: ModelContext? = nil, feed stored: Feed? = nil,
               models: ArticleModels = ArticleModels()) throws -> Feed {
        let target = target ?? context
        let feed = stored ?? feeds.first { $0.sourceURL == parsed.sourceURL.absoluteString } ?? Feed(title: parsed.title, symbol: "dot.radiowaves.left.and.right")
        if feed.modelContext == nil { target.insert(feed) }       // a fetched feed counts as inserted again, and its save writes it
        // Each value is assigned only when it differs (#303): SwiftData counts an assignment of the same value as a change, and the save
        // writes every changed model; a feed that answers 200 with the content it had would otherwise write all its bodies again.
        update(feed, \.sourceURL, parsed.sourceURL.absoluteString)
        update(feed, \.siteURL, parsed.siteURL?.absoluteString ?? feed.siteURL)
        update(feed, \.iconURL, parsed.iconURL?.absoluteString ?? feed.iconURL)
        if !feed.customTitle { update(feed, \.title, parsed.title) }
        if let folder { update(feed, \.folder, SingleLineText.name(folder)) }
        func model(_ id: UUID) throws -> Article {
            if let article = models.byID[id] { return article }
            if target === context, let article = articleIndex[id] { return article }
            guard let article = try target.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.id == id })).first else {
                throw CocoaError(.fileReadUnknown)      // the index knows an article the store does not: apply the feed on its own
            }
            models.byID[id] = article
            return article
        }
        for entry in parsed.entries {
            let identity = Self.identity(feedAddress: parsed.sourceURL.absoluteString, entry: entry)
            let existing = try index.articleID(identity: identity, feedID: feed.id, sourceID: entry.sourceID).map(model)
            let article = existing ?? Article(feedID: feed.id, title: entry.title, summary: entry.summary,
                                              publisher: entry.url?.host ?? "", publishedAt: entry.publishedAt ?? .distantPast, receivedAt: receivedAt)
            if existing == nil { target.insert(article); models.byID[article.id] = article; index.add(article.id) }
            update(article, \.feedID, feed.id)         // an article kept after unsubscribing, found again by the same address
            let oldIdentity = article.identityKey
            if let url = entry.url {
                update(article, \.identityKey, identity)
                update(article, \.originalURL, url.absoluteString)
            } else if article.identityKey == nil { article.identityKey = identity }
            index.update(article.id, identity: article.identityKey, from: oldIdentity)
            update(article, \.title, entry.title)
            let available = isContentAvailable(article, at: receivedAt)
            if available {
                update(article, \.summary, entry.summary)
                update(article, \.imageURL, entry.imageURL?.absoluteString ?? article.imageURL)
            } else { try clearContent(of: article, at: receivedAt, in: target, models: models) }
            if let date = entry.publishedAt { update(article, \.publishedAt, date) }
            let id = article.id
            let snapshot = models.bodiesFetched.contains(id) ? models.bodies[id]
                : try target.fetch(FetchDescriptor<ContentSnapshot>(predicate: #Predicate { $0.articleID == id })).first
            if available, let snapshot {
                if (!entry.body.isEmpty || BodyParagraph.hasImages(entry.bodyParagraphs)) && snapshot.coverageRaw != ContentCoverage.extracted.rawValue {
                    let textChanged = snapshot.text != entry.body
                    if textChanged { snapshot.text = entry.body }
                    update(snapshot, \.coverageRaw, entry.coverage.rawValue)
                    // A changed text has a new format. An unchanged one compares the paragraphs, not their JSON: the encoder does not sort
                    // keys, so the same values can be saved as other bytes, and the body would be written at every refresh (#346).
                    if textChanged || BodyParagraph.values(snapshot.bodyFormatData) != entry.bodyParagraphs {
                        snapshot.bodyFormatData = BodyParagraph.encode(entry.bodyParagraphs)
                    }
                }
            } else if available && (!entry.body.isEmpty || BodyParagraph.hasImages(entry.bodyParagraphs)) {
                let snapshot = ContentSnapshot(articleID: id, text: entry.body, coverage: entry.coverage, bodyParagraphs: entry.bodyParagraphs)
                target.insert(snapshot)
                if models.bodiesFetched.contains(id) { models.bodies[id] = snapshot }
            }
            if index.join(feedID: feed.id, articleID: id, sourceID: entry.sourceID) {
                let membership = FeedMembership(feedID: feed.id, articleID: id, sourceID: entry.sourceID)
                target.insert(membership)
                index.newMembershipKeys.append(membership.key)
            }
        }
        return feed
    }

    /// An entry's identity: its subscription's address and its link, or its source ID when it has no link. The same link in two
    /// subscriptions is two articles (decision 0067).
    static func identity(feedAddress: String, entry: ParsedEntry) -> String {
        identity(feedAddress: feedAddress, link: entry.url?.absoluteString, sourceID: entry.sourceID)
    }
    static func identity(feedAddress: String, link: String?, sourceID: String) -> String { feedAddress + " " + (link ?? "|" + sourceID) }

    /// Assigns `value` only when it differs from the model's (see `merge`).
    private func update<Model: AnyObject, Value: Equatable>(_ model: Model, _ keyPath: ReferenceWritableKeyPath<Model, Value>, _ value: Value) {
        if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
    }

    /// Fetches, with one fetch each, the articles a batch's entries will update and their bodies, into `models` (#303): one fetch per
    /// entry would cost more than the save in a small context saves.
    func prefetch(_ parsed: [(feedID: UUID, feed: ParsedFeed)], index: EntryIndex, into target: ModelContext, models: ArticleModels) throws {
        var ids: [UUID] = []
        for (feedID, feed) in parsed {
            for entry in feed.entries {
                let identity = Self.identity(feedAddress: feed.sourceURL.absoluteString, entry: entry)
                if let id = index.articleID(identity: identity, feedID: feedID, sourceID: entry.sourceID), models.byID[id] == nil { ids.append(id) }
            }
        }
        guard !ids.isEmpty else { return }
        for article in try target.fetch(FetchDescriptor<Article>(predicate: #Predicate { ids.contains($0.id) })) { models.byID[article.id] = article }
        for snapshot in try target.fetch(FetchDescriptor<ContentSnapshot>(predicate: #Predicate { ids.contains($0.articleID) })) { models.bodies[snapshot.articleID] = snapshot }
        models.bodiesFetched.formUnion(ids)
    }

    /// The content of an article that left retention while a feed still carries it: as `removeContent`, for one article, in `target`.
    private func clearContent(of article: Article, at: Date, in target: ModelContext, models: ArticleModels? = nil) throws {
        if article.contentDeletedAt == nil || !article.summary.isEmpty || article.imageURL != nil {
            article.contentDeletedAt = article.contentDeletedAt ?? at
            article.summary = ""; article.imageURL = nil
        }
        let id = article.id
        for snapshot in try target.fetch(FetchDescriptor<ContentSnapshot>(predicate: #Predicate { $0.articleID == id })) { target.delete(snapshot) }
        if models?.bodiesFetched.contains(id) == true { models?.bodies[id] = nil }
    }

    public func updateSubscription(_ feed: Feed, title: String, folder: String) throws {
        try reloadIfNeeded()
        guard let feed = self.feed(id: feed.id) else { return }
        let title = SingleLineText.name(title)
        guard !title.isEmpty else { throw FeedImportError.missingTitle }
        feed.title = title; feed.folder = SingleLineText.name(folder); feed.customTitle = true
        try save(); publishSubscriptionChange(titlesChanged: true)
    }

    /// Keeps the icon a subscription's home page names (#441), unless the subscription changed its address or got an icon meanwhile.
    /// The library's own model takes the value, so the views that read it are notified.
    func setPageIcon(_ icon: URL, feedID: UUID, sourceURL: String) throws {
        try reloadIfNeeded()
        guard let feed = feed(id: feedID), feed.sourceURL == sourceURL, feed.iconURL == nil else { return }
        feed.iconURL = icon.absoluteString
        try save()
    }

    public func unsubscribe(_ feed: Feed) throws {
        try reloadIfNeeded()
        guard let feed = self.feed(id: feed.id) else { return }
        for membership in memberships where membership.feedID == feed.id { context.delete(membership) }
        context.delete(feed)
        // Keep articles and bodies. Subscription removal is not article deletion.
        try save(); try reload()
    }

    public func setRead(_ article: Article, _ value: Bool) throws {
        try reloadIfNeeded()
        guard let article = self.article(id: article.id) else { return }
        guard article.isRead != value else { return }
        let wasRead = article.isRead
        article.isRead = value
        try save()
        updateUnreadCounts(article, wasRead: wasRead)
    }

    public func content(articleID: UUID, at: Date) throws -> ArticleContent? {
        try reloadIfNeeded()
        guard let article = articleIndex[articleID], isContentAvailable(article, at: at) else { return nil }
        let request = FetchDescriptor<ContentSnapshot>(predicate: #Predicate { $0.articleID == articleID })
        let snapshot = try context.fetch(request).first
        let savedBody = snapshot?.text ?? ""
        let body = savedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : savedBody
        let summary = article.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        // A body of images only is shown as the feed gives it, like a body with text.
        let images = body.isEmpty ? BodyParagraph.decode(snapshot?.bodyFormatData, matching: savedBody).flatMap { BodyParagraph.hasImages($0) ? $0 : nil } : nil
        guard !body.isEmpty || images != nil || !summary.isEmpty else { return nil }
        if let images {
            return ArticleContent(articleID: articleID, text: "", summary: summary, coverage: ContentCoverage(rawValue: snapshot?.coverageRaw ?? "") ?? .unavailable,
                                  originalURL: article.originalURL.flatMap { ArticleURL.validated($0) }, bodyParagraphs: images)
        }
        return ArticleContent(articleID: articleID, text: body.isEmpty ? summary : body, summary: summary,
                              coverage: body.isEmpty ? .summaryOnly : ContentCoverage(rawValue: snapshot?.coverageRaw ?? "") ?? .unavailable,
                              originalURL: article.originalURL.flatMap { ArticleURL.validated($0) },
                              bodyParagraphs: body.isEmpty ? nil : BodyParagraph.decode(snapshot?.bodyFormatData, matching: body))
    }

    public func markDisplayed(articleID: UUID, at: Date) throws {
        try reloadIfNeeded()
        guard let article = articleIndex[articleID],
              try content(articleID: articleID, at: at) != nil else { return }
        guard !article.isRead || article.firstReadAt == nil else { return }
        let wasRead = article.isRead
        // Written through a small context of its own (#249): a save in the library context walks every registered model (about 8 ms
        // per change with 10,000 articles), and a read mark comes with every article shown. The library context then fetches the
        // article again, which gives its instance the saved values; that does not notify the article, so `readRevision` does.
        let writer = ModelContext(container)
        writer.autosaveEnabled = false
        guard let stored = try writer.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.id == articleID })).first else { return }
        stored.isRead = true
        if stored.firstReadAt == nil { stored.firstReadAt = at }
        do { try saveHook?(); try writer.save() }
        catch { rollback(); throw error }
        // Saved. If the refetch fails, the next change reloads the library first (`needsReload`); the mark is not reported as failed.
        if (try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.id == articleID }))) == nil { needsReload = true }
        updateUnreadCounts(article, wasRead: wasRead)
        readRevision += 1
    }

    func save(_ modelContext: ModelContext? = nil) throws {
        // Mutations must resolve models only after recovery has loaded this context.
        guard !needsReload else { throw CocoaError(.fileReadUnknown) }
        do { try saveHook?(); try (modelContext ?? context).save() }
        catch { rollback(); throw error }
    }

    /// Saves a small context of a write (architecture 3), with the same hook as `save()`. The caller rolls back on failure.
    func save(writer: ModelContext) throws {
        guard !needsReload else { throw CocoaError(.fileReadUnknown) }
        try saveHook?(); try writer.save()
    }

    func rollback() {
        context.rollback()
        noteContext.rollback()
        // ContentRetentionTests.failedSaveRollsBackAndDoesNotNotify reproduces
        // changed registered models after a failed save on macOS 26.6.2 / Xcode 26.6.
        // Reload committed values using a fresh context for the same store.
        context = ModelContext(container)
        context.autosaveEnabled = false
        noteContext = ModelContext(container)
        noteContext.autosaveEnabled = false
        try? reload()
    }
}

public enum ReaderNavigation {
    public static func isForward(from: UUID?, to: UUID?, in ids: [UUID]) -> Bool {
        guard let from, let to, let old = ids.firstIndex(of: from), let new = ids.firstIndex(of: to) else { return true }
        return new >= old
    }
    public static func move(_ selected: UUID?, by offset: Int, in ids: [UUID]) -> UUID? {
        guard !ids.isEmpty else { return nil }
        guard let selected, let index = ids.firstIndex(of: selected) else { return ids.first }
        return ids[min(max(0, index + offset), ids.count - 1)]
    }
}

/// Where an entry's article is, looked up instead of scanned (#131): built once from the library, then kept up to date by every
/// change until a full reload invalidates it. The first article with an identity wins, as the scans did.
/// Finds a feed's entries among the library's articles: by identity, or by the source ID the feed last used. It holds IDs, not models,
/// because a refresh batch is written in a small context of its own (#303). `changedArticleIDs` and `newMembershipKeys` say what a batch
/// wrote; the library context refetches only those, into `changedArticles` and `newMemberships`, for the publication.
final class EntryIndex {
    var changedArticleIDs: Set<UUID> = []
    var newMembershipKeys: [String] = []
    var changedArticles: [UUID: Article] = [:]
    var newMemberships: [FeedMembership] = []
    private var knownIDs: Set<UUID> = []
    private var articleByIdentity: [String: UUID] = [:]
    private var priorArticleID: [UUID: [String: UUID]] = [:]
    private var members: [UUID: Set<UUID>] = [:]

    init(articles: [Article], memberships: [FeedMembership]) {
        for article in articles {
            knownIDs.insert(article.id)
            if let key = article.identityKey, articleByIdentity[key] == nil { articleByIdentity[key] = article.id }
        }
        for membership in memberships { _ = join(feedID: membership.feedID, articleID: membership.articleID, sourceID: membership.sourceID) }
    }
    /// The article with this identity, or the one this feed last had under the same source ID.
    func articleID(identity: String, feedID: UUID, sourceID: String) -> UUID? {
        articleByIdentity[identity] ?? priorArticleID[feedID]?[sourceID].flatMap { knownIDs.contains($0) ? $0 : nil }
    }
    func add(_ id: UUID) { knownIDs.insert(id) }
    func update(_ id: UUID, identity: String?, from oldIdentity: String?) {
        changedArticleIDs.insert(id)
        guard identity != oldIdentity else { return }
        if let oldIdentity, articleByIdentity[oldIdentity] == id { articleByIdentity[oldIdentity] = nil }
        if let identity, articleByIdentity[identity] == nil { articleByIdentity[identity] = id }
    }
    /// True when the feed did not have the article yet.
    func join(feedID: UUID, articleID: UUID, sourceID: String) -> Bool {
        guard members[feedID, default: []].insert(articleID).inserted else { return false }
        if priorArticleID[feedID, default: [:]][sourceID] == nil { priorArticleID[feedID, default: [:]][sourceID] = articleID }
        return true
    }
    func clearChanges() {
        changedArticleIDs.removeAll(keepingCapacity: true); newMembershipKeys.removeAll(keepingCapacity: true)
        changedArticles.removeAll(keepingCapacity: true); newMemberships.removeAll(keepingCapacity: true)
    }
}

/// The article models and bodies one write has fetched or made, so each is fetched once (#303). `bodiesFetched` says for which articles
/// `bodies` is complete (an ID there without a body has none).
final class ArticleModels {
    var byID: [UUID: Article] = [:]
    var bodies: [UUID: ContentSnapshot] = [:]
    var bodiesFetched: Set<UUID> = []
}
