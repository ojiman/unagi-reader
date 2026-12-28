# Unagi Reader specification

What the app promises the person, and the rules a change must keep. Why the product exists is in the [vision](vision.md); how it is built is in the [architecture](architecture.md); why each rule is so is in the [decision records](decisions/README.md). How to write this file: [spec-style.md](spec-style.md).

- **What is here.** The promises, the terms, the keys, the data rules, the rules of each feature, what is never built, and the acceptance scenarios. Sizes, colours, timings and labels that only describe the look are not here: the code and its tests are the source for them.
- **Status marks.** A rule that is not built yet ends with `[not built #issue]`. A rule with no mark is built.

## 1. Purpose and scope

- The value, the user and the questions to ask when in doubt are in the [vision](vision.md): read → note → understand, in one app, with no waiting.
- The app runs on the person's own Mac. No backend, no account, no sync.
- A new library starts empty. From 1.0, an update keeps the library (7.1). If the library cannot be opened, the app shows an error and never deletes or recreates it.

## 2. Promises

- The screen and the keys stay smooth; focus, the reading position, Japanese input and the system's accessibility are kept.
- Whatever body text can be had is shown readably. When none can be had, the RSS summary and a link to the original page keep the reading going. The app shows the feed's text only and never promises the full text (decision 0056).
- Read is history, Star is "come back to chew on this", and the note is the one place for the person's own words. They are independent.
- Article text within the retention period and the note can be read offline. Nothing the person wrote is deleted by the app.
- The app has no AI of its own (section 5).

### 2.1 No waiting: budgets

The vision promises that reading and typing never wait. These are the budgets a change must not break. A pull request that changes a budgeted path records its measurement in its description, or says that it was not measured; measuring a budget does not mean it passed.

| ID | Budget | How it is measured |
|---|---|---|
| W1 | `j` / `k` to the start of the next article's display: 95th percentile ≤ 100 ms, maximum ≤ 200 ms | Release build, `--reading-benchmark --performance-output <file>` (`selectionMilliseconds`), the synthetic library of `BenchmarkFixtureTests` (100 subscriptions, 10,000 articles) |
| W2 | No main-thread stall over 100 ms while reading with keys, while typing in the note, or while a refresh runs | The same run: `schedulingGapsOver100ms` is empty |
| W3 | Launch to a list with articles: ≤ 1 s with the same library, on a copy of the app that has been launched before. A copy's first launch (after an install or an update) is recorded separately and has no budget | The same run, on the second or a later launch of the same copy: `launchMilliseconds`, from the kernel's process start time to the first visible list draw with rows |

## 3. Reading and the note

### 3.0 Terms

These words mean the same thing in this specification, the user guide, the decision records and the issues. "Code" is where the term lives in the code. The areas of the screen are in 3.1.1.

**Subscriptions**

| Term | Meaning | Code |
|---|---|---|
| subscription | One feed the person follows; one row in the sidebar | `Feed` |
| source name | The name of a subscription, shown in the sidebar and on each article in the list. The sidebar section's heading is **Subscriptions** | `Feed.title` |
| feed | An RSS 1.0, RSS 2.0 or Atom document; its address is `Feed.sourceURL` | `FeedParser`, `ParsedFeed` |
| folder | A one-level group of subscriptions. It exists only by name and disappears with its last subscription | `Feed.folder` |
| Unfiled | Subscriptions in no folder. Not usable as a folder name | empty `Feed.folder`, `FolderPicker` |
| scope | What the list shows: all articles, unread, Star, a folder or one subscription | `ReaderWorkspaceScope` |

**Articles and reading**

| Term | Meaning | Code |
|---|---|---|
| article | One item of a feed | `Article` |
| body | The text to read: what the feed provided (a body an earlier version extracted from the page is kept and shown the same way) | `ContentSnapshot`, `ArticleContent` |
| RSS summary | The short description the feed gives an article | `Article.summary` |
| read / unread | An article becomes read, and its first read time is saved, when its body or RSS summary is actually shown in the article area | `Article.firstReadAt`, `ReaderStore.markDisplayed` |
| Star | The mark "come back to chew on this" (3.2) | `Article.starredAt` |
| retention period (Retention) | Days the body and RSS summary are kept: 7, 30, 90 or 365 | `RetentionPolicy`, `ReaderSettings` |
| expired | A body or RSS summary past the period. It is deleted; the Star, title and URL stay | `Article.contentDeletedAt`, `ReaderStore.purgeExpired` |

**Fetching and adding**

| Term | Meaning | Code |
|---|---|---|
| refresh | Fetching the feeds again for new articles: by hand, at launch, on return, every 10 minutes | `FeedRefreshController` |
| add sheet | The sheet that adds a subscription from a URL | `SubscriptionSheet` |
| check | Fetching and parsing the URL being typed to see if it can be added | `FeedChecker`, `FeedCheckRequest` |
| feed discovery | Finding the feed a site's page announces | `FeedDiscovery` |
| OPML | The file format that carries a list of subscriptions, for import and export | `OPMLParser`, `OPMLImporter`, `OPMLImportFlow`, `OPMLWriter`, `OPMLExportFlow` |

**The note and screen parts**

| Term | Meaning | Code |
|---|---|---|
| note | The app's one Markdown note (3.3) | `Note` |
| **Copy Markdown** | Puts the note's text, unchanged, on the pasteboard (3.3) | `NotePanel`, `ReaderView.copyNote` |
| list title | The scope's name above the list, with a count only while filtering (3.1.4) | `ListHeader` |
| ✕ | The button at the top left of the right column. It closes the original page, and the note | `OriginalPageView`, `NotePanel` |
| Settings | The settings window: **General**, **Articles** and **Shortcuts** (3.7) | `ReaderSettingsView` |

**Word use**

- Say "original page" for the web page. "Original" alone (**Show Original**, **Return to Original**) is only the article's untranslated text, in translation (3.6).
- "The list" is the article list; a list in the note is a "Markdown list".
- Quote screen labels exactly, in the English source text of the String Catalog ([spec style](spec-style.md)); the other display languages translate it (3.7).

### 3.1 The screen and reading

The screen has **four areas**. Reading shows three of them side by side (sidebar, list, article); the note joins on the right of the article only while it is open. How the areas are arranged is a **layout**; there are four (3.1.2).

#### 3.1.1 Areas

| Area | Code | Role |
|---|---|---|
| sidebar | `ReaderView.sidebar`, `SidebarRow` | Choose what to read (Feeds, folders, subscriptions) |
| list | `NativeArticleList`, `ListHeader` | The articles of the chosen scope |
| article | `ArticleDetailView`, `NativeArticleText` | The article's body (the RSS view) |
| original page | `OriginalPageView` | The original web page in an in-app browser, in place of the article area |
| note | `ReaderView.notePanel` (inspector) | The one Markdown note (3.3) |

#### 3.1.2 Four layouts

| Layout | Areas shown |
|---|---|
| normal | sidebar, list, article |
| original page | list, original page. The sidebar folds; the page uses the article's and the sidebar's width |
| note beside the article | article, note. The sidebar and the list fold |
| note with the list | list, article, note. The sidebar folds |

```
normal                original page (v)     note beside article   note with the list
┌────┬────┬───────┐  ┌────┬─────────┐      ┌─────────┬─────┐     ┌────┬───────┬─────┐
│side│list│article│  │list│original │      │ article │note │     │list│article│note │
│bar │    │       │  │    │  page   │      │         │     │     │    │       │     │
└────┴────┴───────┘  └────┴─────────┘      └─────────┴─────┘     └────┴───────┴─────┘
```

#### 3.1.3 Changing the layout

| Action | Result |
|---|---|
| `v` | normal → original page. The list keeps its width and moves to the left edge |
| `Esc`, the ✕, `j` / `k`, a click in the list | original page → normal, whichever way it was closed. With `j` / `k` or a click, the chosen article is shown |
| `n`, `⌥⌘I`, the note button | normal → note beside the article. The note's editor takes the keyboard: the caret where the person left it, at the end of a note they never placed it in (decision 0064). `n` works only when no editable field is being typed in. Opening writes nothing into the note |
| the same action again | Closes the note and returns to the screen before (scope, chosen article, reading position) |
| the layout button (in the note band) | note beside the article ⇄ note with the list. The chosen article, the scroll position and the note's text do not change. No key |
| `Esc`, the note's ✕ | Closes the note and shows the same article in the normal layout, with the list selection on it. While Japanese text is being composed, `Esc` cancels the composition first |
| `Esc` with the original page and the note both open | Closes what has the keyboard: in the note, the list or the article, the note closes and the page stays; in the page, the page closes and the note stays (a field of the page keeps its own `Esc`). A second `Esc` closes the other |
| `j` / `k` (focus in the article or the list) | Next / previous article with the note still open. In the note editor they type letters |
| `⌥⌘↑` / `⌥⌘↓`, the arrows above the note | Change only the article, with the note still open |

- The original page stays hidden behind a loading indicator until it has painted its first content or finished loading (#218). A failed load shows its own sentence.
- Layout changes move, except where a motion broke the app or made it worse: in a narrow window the list folds and returns at once (#222), and closing the note is not the reverse of opening it (decision 0070). With Reduce Motion nothing moves (decisions 0044, 0046, 0049).
- Opening or closing the note and switching its layout never change the window frame, the chosen article or the scroll position.

#### 3.1.4 Rules per area

**Bands** (decision 0057)

- There is no system toolbar. Each column has its own band at the top of the window, and a band folds with its column. Dragging an empty part of a band moves the window.
- Every band control also has a menu bar command; the keys stay as they are (3.1.5).
- In full screen the bands stay at the top of the screen. Revealing the menu bar brings the system's title bar down with the window buttons, add subscription and refresh. Leaving full screen returns the window to its old size, on a screen that still exists.

**Sidebar**

- Choose the scope from Feeds (all articles, unread, Star) and **Subscriptions** (folders and subscriptions). Each subscription shows its site icon.
- Each folder stays open or closed as the person left it, also after a restart; at the first launch all are closed, and a folder made again after it disappeared starts closed.
- While a refresh runs, the refresh button shows it and stays enabled; pressing it again does nothing.
- No Hide Sidebar button. The sidebar shows and folds only with the layout: a drag of its edge that would fold it, or bring it out while it is folded, springs back (#389).

**List**

- The list title keeps the scope name visible when the sidebar folds. Counts stay in the sidebar; only a nonempty filter adds its result count.
- Publication time: the time for today, date and time for earlier days, the year too for other years. An unknown time is "—"; the received time is never shown instead.
- Order: the newest publication time first; an unknown time goes last.
- A publication time later than the moment the article was first received orders as that moment, so a feed that dates an article in the future cannot hold the top of the list. Articles that order as the same moment follow their publication time, so the order is the same after a refresh and after a restart. The row and the article still show the feed's time.
- New articles from a refresh: when the list is at the top, they appear at their place in the order; when it is not, the article being read does not move. The selected article stays selected. Manual and automatic refreshes behave the same.
- Unread and read rows look different; the selected row keeps readable contrast.

**List filter** (decision 0055)

- The magnifier or `/` opens the system's search field with the cursor in it. While it has text it stays open, also across scopes, and the filter applies; left empty, a click elsewhere closes it. `Esc` in the empty field closes it and gives the list the keyboard.
- Typing narrows the list at once to the articles of the current scope whose title or feed summary contains the text, ignoring case, accents and full-width letters. Not the body, the saved full text or the note. Clearing the field restores the list.
- The filter is not kept across launches.
- The chosen article stays chosen if it still matches. `j` / `k` move through the filtered list.
- While Japanese text is being composed, the list does not change.
- Typing never waits on the network or on a reload (budget W1, 2.1).
- Not built: saved filters, search of bodies or of the note, search across scopes, "mark all as read".

**Article**

- Above the title, the article's source name, the same name its list row shows (the site's address only when its subscription is gone). Below it, the publication date and time in the system's time zone and format, or "Publication date unknown".
- Opening an article shows the feed's body (or the RSS summary) as it is; it never fetches the original page or swaps the text (decisions 0033, 0056). For more, `v` (in the app) or `b` (the browser).
- The feed's HTML is shown as the feed gives it, with no handling per site (decision 0066). Links, quotes, headings, lists, code and tables keep their structure; a link opens in the default browser. Copy keeps list markers, line breaks and tabs.
- Images appear where the feed puts them, never wider than the text. A late image never moves the text being read; a failed or offline one gives back its space. A body of images only, such as a comic, is shown as its images. Selecting, copying and **Send Article to Note** take the text without the images.
- An article becomes read when its body or RSS summary is actually shown in the article area. Scrolling the list or fetching the body does not mark it read. Receiving or showing it again does not change the first read time.

**Note**

- The rules are in 3.3. The width is kept across launches; whether the note is open is kept while the app runs.

#### 3.1.5 Keys

| Key | Action |
|---|---|
| `j` / `k` | Next / previous article |
| `s` | Star on / off |
| `n` | Open / close the note (as the note button and `⌥⌘I`), when no editable field is being typed in |
| `m` | Read / unread |
| `b` | Open the original page in the default browser |
| `v` | Open the original page in the app |
| `Esc` | Close the original page or the note and return to the same article at its reading position; with both open, the one that has the keyboard (3.1.3). While Japanese text is being composed, it cancels the composition first (decision 0050) |
| `/` | Open the list filter and put the cursor in it, when no editable field is being typed in |
| `t` | Translate the open article / show the original, when no editable field is being typed in |
| `i` | Send the article to the note (3.3), when no editable field is being typed in |
| `⌘K` | Send the article to the note (3.3) wherever the keyboard is, also in the note's editor. It is the key of Article ▸ Send Article to Note |

- `j`, `k`, `s`, `n` and `b` also work in the original page. There `b` opens the article's address, as the globe button does, even after a link in the page was followed.
- In text fields (the note editor too), during input-method composition and with modifier keys, typing and the standard actions come first.
- Everything important can be done with the keyboard alone. Actions inside the external browser are out of scope.

### 3.2 Star

A **Star** is the mark "come back to chew on this". An article has a Star or not; the app saves the state and when it was given.

- `s` and the Star button change the same state.
- Starring or unstarring never changes the read time.
- Unstarring removes the article from the Star list; starring again uses a new time.
- Unstarring the chosen article keeps it shown and in place until the person moves on.
- When the body expires, the Star, title and URL stay.
- A Star never does anything to the note.
- Not built: a screen to organize Stars, a flow that makes notes from Stars (decision 0019).

### 3.3 The note, retention and deletion

The **note** is the app's **one** plain-text Markdown document ([decision 0049](decisions/0049-one-note-and-no-ai-of-its-own.md)). Opening and layout are in 3.1.2 and 3.1.3.

**Basics**

- No list of notes, no new note, no name, no folders, no delete, no undo of a delete. No goals, tags, search or nesting.
- Every change is saved; the next launch continues where the person stopped.
- The text is saved exactly as typed. A failed save is never shown as saved. Input-method composition is never disturbed.
- Nothing writes into the note unless the person types, pastes, or runs **Send Article to Note** (below): not the app, not an AI, not opening, closing or a layout change.

**Editor**

- Plain Markdown text with the system's text services, undo, Japanese input and Writing Tools (5.1).
- The panel's edge can be dragged and never folds the panel; the width is kept across launches. Opening the note or bringing the list back never squeezes the article below its minimum; a saved width the window cannot hold is shown narrower and stays saved.
- Styling is for display only; the saved text never changes. Headings (`#` to `######` and a space) and Markdown list items (`-`, `*`, `+`, `1.`, `1)`) are styled. Return does not continue a list; quotes and dashes are not replaced. Nothing is styled during Japanese composition.
- Paste and drop insert plain text only.
- Not built: bold, italic, code, tables, check lists, a preview.

**Copy Markdown**

- In the note's band. Copies the note's text exactly, as UTF-8 text on the system pasteboard, the end unchanged.
- Disabled when the note is empty or only whitespace.
- The app starts no other app, makes no file and uses no network. A copy is confirmed by a check mark, with no dialog (VoiceOver says "Note copied"); a failure shows the error.

**Send Article to Note** ([decision 0059](decisions/0059-send-the-article-to-the-note.md))

- One command that puts the open article's source into the note: `i` or `⌘K` (3.1.5), the band button beside the note button, or Article ▸ Send Article to Note. Clicking the button does not move the keyboard.
- `⌘K` works wherever the keyboard is: in the list, in the article, in the note's editor (where a letter key would only be typed), in the filter field, and with the note closed. With the original page shown the command is off and the page keeps `⌘K`.
- With no article chosen, it does nothing.
- What it inserts, as plain text:
  - No text selected in the article: one line, `[Title](URL)`.
  - Text selected in the article: the selection with `> ` at the start of each line, then the line `> — [Title](URL)`. The selection counts wherever the keyboard is; it stays shown in the article when the keyboard moves. A selection that belongs to another article never counts.
  - The title and the URL are written so that the line stays valid Markdown (`NoteClip`). With no title the line is the URL; with no URL it is the title.
  - With a translation shown (3.6) it inserts the line `[Title](URL)` only, never the translated text.
- Where it goes: after the note's selection or caret, where the person last left it; at the end of the note if the note was never used. A selection in the note is not replaced. The text is a paragraph of its own, and the note's caret then sits after it.
- The note closed: the note opens as with `n` (3.1.3), then the text is inserted at the end of the note. The article, the list selection and the reading position do not change.
- The keyboard does not move into the note, so `j` / `k` keep working.
- It is one undo step of the note's own undo.
- Where the text went is shown briefly; VoiceOver says "Sent to note". Nothing is shown when nothing was inserted.
- While Japanese text is being composed in the note, it does nothing and the composition is not disturbed.
- A failed save is shown as with typing and never reported as done; the inserted text stays in the editor.
- The same article sent twice is inserted twice. No record, link or mark is kept about the article.
- No network and no fetch of the original page.
- Not built: inserting the whole body, a summary, a new note, sending automatically, a list of the sent articles, and running it from the original page.

**Retention and deletion**

| What | Kept | Counted from |
|---|---|---|
| article body and RSS summary | 30 days by default; 7, 30, 90 or 365 in Settings | unread: first received; read: first read. Receiving or showing again does not extend it |
| Star, title, URL | after the body expires too | — |
| the note's text | until the person deletes the characters (also after an article expires, its body is deleted, or a subscription is removed) | — |

- Shortening the period asks the person to confirm what will go.
- Nothing deletes all bodies and RSS summaries at once; the retention period removes them (decision 0061).
- An expired body or summary is deleted; the article shows that it was, and keeps the link to the original page.
- There is no way to delete the note itself.

### 3.4 Favicons and images

- A subscription's favicon and an article's image are different things.
- A subscription's icon is the one its feed names. Without one, the app reads the site's home page once and uses the icon it names (`<link rel="icon">`, or `apple-touch-icon` when there is none), else the site's `/favicon.ico`. A page that cannot be read is tried again at the next refresh; a typed feed address gets its icon at its first refresh.
- An article's image comes first from the RSS/Atom feed. For Hatena Bookmark, the article image metadata is used.
- No image, a failed image or being offline never stops reading. A late image never changes a row height, the selection or the scroll position.
- Images are cached for reuse; the cache is not part of what the app promises to keep.

### 3.5 Adding and managing subscriptions

**Adding from a URL**

- A subscription is added from an RSS or Atom URL. The add sheet has only the URL field, **Cancel** and **Add** (decision 0032).
- An `http://` address is checked, and subscribed, as `https://`. An address with a port number is used as typed (decision 0040). A feed that is only on `http://` is not supported, and the app says so (decision 0053).
- A site's URL works too: the app finds the feeds the page announces (`<link rel="alternate" type="application/rss+xml">` and the like), uses the first, shows its URL, and subscribes to it. A saved subscription's refresh does not do this (decision 0038).
- The URL is checked while it is typed (decision 0036):
  - Shortly after typing stops (at once after a paste), the app fetches and parses it and shows the result under the field: checking, the feed name, or why it failed.
  - **Add** is enabled only when the feed could be read (parsed as RSS 1.0, RSS 2.0 or Atom, not only a 200 answer). The checked feed is the one added.
  - While typing, a URL whose host does not look complete (`https://exa`, `https://example.c`) is not sent. Return sends names such as localhost too.
  - A URL already subscribed says so and is not added.
  - Each cause of failure has its own short sentence. When the only problem is control characters that XML forbids, they are removed and the feed is read.
- Direct XML input and the synthetic sample appear only when the sheet is opened with ⌥ held (for checking failures).

**The folder when adding**

- Opened from the ＋ on a folder row, the sheet adds to that folder and says so in its heading.
- Opened elsewhere, a folder field with candidates (the same part as **Move to Folder…**) appears once the feed is read, when at least one folder exists. Return with nothing chosen adds to Unfiled. A new name offers to create the folder and add (decision 0037).

**Importing OPML**

- File ▸ Import OPML….
- Subscriptions are added at once in one save; articles arrive afterwards. Folders are one level: deeper levels go into the top folder. Existing subscriptions are neither added again nor moved.
- The result is one alert (decision 0041): how many were added, then one line for each of these that is not zero: already subscribed (left as they are), changed to HTTPS, failed. A file that cannot be read says so, with the reason.

**Exporting OPML**

- File ▸ Export OPML…. The file holds the subscriptions and their folders, nothing else. Nothing is fetched, and there is no limit on the number of subscriptions. Importing the file into an empty library gives the same subscriptions and folders (decision 0063).
- A written file shows no message; a file that cannot be written shows the reason.

**Managing subscriptions**

- Right-click a subscription: refresh, rename (in the row itself), move to a folder, unsubscribe (decision 0043).
- **Unsubscribe…** asks to confirm and says that articles and their content stay in the library. Removing the selected subscription returns to **All Articles**.
- A subscription moved to another folder goes to its new place, and the folder opens.
- Two ways to move to a folder: **Move to Folder…** (a chooser that filters folders as the person types, offers to create a new one, and has **Unfiled**) and drag and drop in the sidebar. A folder is made by moving its first subscription into it.
- A folder can be renamed (a name that already exists joins the two folders) and shows the articles of all its subscriptions. No empty folders and no nesting: a folder disappears with its last subscription.
- Each subscription's entries are its own articles (decision 0067). A page that two subscriptions carry, such as a social bookmark feed and the page's own site, is two articles, each with its own feed's title, date and text, and each read, starred and counted on its own. Subscribing again to an address finds the articles kept after unsubscribing.
- Not built: following a site with no feed through its page (allowed by promise 2 since [decision 0074](decisions/0074-a-site-with-no-feed-followed-through-its-page.md)).

### 3.6 Translation

A button translates the open article into another language, on the Mac, with the system's Translation framework. It uses the system session and in-memory state described in [architecture 3.2](architecture.md#32-indexes-and-late-results); the policy is in decision 0054.

**Command**

- The article band's translate button, `t` (3.1.5) and View ▸ Translate do the same: translate the title and the body of the open article, in place; again, show the original.
- Only the article's reader text (the feed's text) is translated. The note, the list and the sidebar are never translated.
- The command is off while the original page is open, and its help says how to return.
- Links in the translated text are plain text.
- Translation is not sticky: moving to another article shows that article in its original language and stops the running translation. Nothing is translated that the person did not ask for.

**While it works and when it is done**

- The article band says how far it is (paragraphs done of all), or that the system is preparing languages. Title and paragraphs change from the top as results arrive. The reading position is kept.
- When done, it says the language pair, with **Show Original**.
- If the article is already in the target language, it says so and nothing else happens.
- A failure is one short sentence, never an alert: the pair is not supported; the download was not allowed; the language pack is missing and the Mac is offline. If one paragraph fails, its original text stays and the band says how many failed.

**Language**

- The target is **Article Translation** in Settings (3.7): **Match System**, then every target language the system reports.
- Match System uses the first of the Mac's preferred languages that the system can translate into, compared by language and script (region ignored), or English if none can. It follows later changes of the Mac's preferences.
- A manual choice is remembered across launches until Match System is chosen again; changing the display language never changes it.
- The article's language is compared with the target, never with the display language.
- Changing the target starts no translation: a shown translation returns to the original, running work is dropped, and the next press uses the new target.
- A remembered target that the system no longer reports is kept; a press says the pair is not supported.

**Core rules** (decision 0054)

- A late answer for another article, another language, another press or a changed body is dropped. If a feed refresh changed the body, the translation is dropped and the original shows.
- A translation is not stored: it is not in the library and not under the retention rules. It is kept in memory for a few recently translated articles and is gone when the app closes.
- Translating never blocks the main thread, and starts only when the person presses.

**Privacy.** Text never leaves the Mac. The only network use is the system downloading a language pack, which the system asks the person to allow. It does not need Apple Intelligence.

Not built: translating the original page, an "always translate" choice per subscription, original and translation side by side, translated titles in the list, links kept in the translated text.

### 3.7 Settings

The settings window (Unagi Reader ▸ Settings…, `⌘,`) has the panes below. Settings stay few: what is used often sits beside the content it acts on, not here.

| Pane | Holds | Code |
|---|---|---|
| General | the theme, the article's text size, and the display language | `ReaderSettingsView`, `AppearancePicker` |
| Articles | the article's translation target (3.6) and the retention period (3.3) | `ReaderSettingsView` |
| Shortcuts | the keys, to read | `ShortcutList`, `ReaderShortcuts` |

- The window opens on the pane that was shown last.
- Every choice is kept across launches and applies at once, except the display language (below).

**Language**

| Setting | Choices | Match System |
|---|---|---|
| **Article Translation** | **Match System**, then the system's translation languages | the first of the Mac's preferred languages the system can translate into, or English (3.6) |
| **App Language** | **Match System**, English, Japanese, Simplified Chinese, Traditional Chinese, Korean, Spanish, Brazilian Portuguese | chosen the way macOS chooses an app's language from the Mac's preferred languages (for example `zh-TW` gives Traditional Chinese), or English |

- The two choices are independent; a manual choice in either is remembered across launches until Match System is chosen again.
- The display language changes the app's own text (labels, menus, help, errors, accessibility), never the person's subscriptions, articles or note.
- The display language is the app's language in System Settings ▸ General ▸ Language & Region ▸ Applications: a change in either shows in the other. It applies at the next launch, and the pane says so. The app does not restart itself.
- Only languages with bundled translations are offered; a missing UI translation falls back to English.
- The user guide names the display languages that were prepared with AI and not reviewed by a person, and says how to report a wrong translation (decision 0060).

**Theme**

- **System** (light or dark as macOS is set; never Sepia), **Light**, **Dark** and **Sepia** (a light look on a warm paper colour, over the whole window). Each choice shows a small picture of the reader in that look.
- In Sepia, body text has a contrast of at least 4.5:1 on the paper, and the secondary text of read rows and source lines stays within 10% of its contrast on white (`ReaderThemeTests`). The colours are in `AppPalette` and `SepiaPalette`.
- The app does not claim that a look rests the eyes.

**Text size**

- **Text Size** has five steps (`ArticleTextSize.steps`). It sets the article's body; the title and date line scale with it. The list, the sidebar and the note keep their sizes (decision 0028).
- A change shows at once in the open article; the paragraph at the top of the article stays at the top.
- Not built: `⌘+` / `⌘−` / `⌘0`, a size for the note or the list.

**Shortcuts**

- **Shortcuts** lists the keys of 3.1.5 and the note's keys, to read, grouped as **Reading**, **List**, **Original Page** and **Note**. Each row shows the key, what it does, and where it does not work.
- Help ▸ Keyboard Shortcuts opens Settings on this pane.
- The list is made from the same definitions the key handlers use, so it shows what the app does.
- Keys cannot be changed (section 6).

## 4. How to decide

Use the [vision](vision.md)'s questions first. Then, in this order:

- **Reading never breaks:** no waiting, no lost position.
- **Opening is not interest:** read is history; Star is interest.
- **The person chooses what to keep:** nothing piles up on its own.
- **Honest about the input:** show what was fetched, as it is.

Never:

- Bypass a restriction to fetch more.
- Fill a missing body by guessing.
- Depend on a server holding the person's reading history.

## 5. AI

The app has **no AI of its own** ([decision 0049](decisions/0049-one-note-and-no-ai-of-its-own.md)). It never summarizes, suggests or writes into the note on its own, never sends text to an outside service, and never uses the network for AI. Everything works without AI.

### 5.1 Writing Tools in the note

- The note editor is a standard macOS text view, so the system shows **Writing Tools** on a Mac with Apple Intelligence, for example from the right-click menu on selected text.
- Writing Tools act only when the person selects text and chooses them. The app adds nothing and does not promise their quality.
- On a Mac where they are not available, writing, editing and copying the note all still work.

### 5.2 Giving the note to another AI

- The person presses **Copy Markdown** (3.3) and pastes the text into any AI. Text leaves the Mac only when the person pastes it.

## 6. Limits and what the app does not build

**Platform and policy**

- macOS 27.0 or later (the support floor). CI builds for 26.6 ([decision 0065](decisions/0065-ci-and-local-verification.md)).
- The source is Apache-2.0. LICENSE and the third-party licenses, copyright notices and NOTICE are shipped. Feeds, articles, trademarks and service terms are not under the app's license.
- Only code, the documents and synthetic samples and tests are published; never the person's subscriptions, history, articles, note or credentials.
- The app is distributed only as the DMG of 7.1: no App Store, no Developer ID signing or notarization ([decision 0068](decisions/0068-an-ad-hoc-signed-dmg-on-github-releases.md)).

**Not built**

| Area | Not built | Why |
|---|---|---|
| Platform | backend, accounts, sync, server-side fetching or AI, shared notes, push notifications | [vision](vision.md) |
| Subscriptions | nested folders, empty folders | 3.5 |
| Note | more than one note; folders, levels, tags, search, goals or learning plans for notes; daily or weekly notes; system sharing services | decisions 0019, 0049 |
| Fetching | taking text from the original page (decision 0056); bypassing paywalls, subscriptions, logins or captchas; a full-text guarantee | section 4 |
| AI | an AI of the app's own (summary, suggestions, draft help or editing of the note: a new decision is needed), keys or API calls in the app, AI off the Mac (Private Cloud Compute and the like), a dedicated link to one AI app (only **Copy Markdown**), sending or recording automatically, a guarantee of facts | decision 0049 |
| Settings | an in-app time zone setting; changing keys; a text size for the note or the list; themes other than the four of 3.7 | 3.7 |

## 7. Acceptance scenarios

The conditions the app must keep passing. "Where it is checked" names the place a condition can be checked. A test that checks a scenario names its ID in a comment (`// PRD-02`), so `grep -rn "PRD-02" Tests` lists the tests of a scenario. Missing numbers belonged to removed scenarios and are not reused.

| ID | Scenario | Passes when | Where it is checked |
|---|---|---|---|
| PRD-01 | Read smoothly, with subscriptions in order | 3.1 holds: the areas, the layouts, appearance, folders and unread counts, the keys, the note opening and closing. No wrong body, no visible stall, no scroll jump; input, input methods and VoiceOver are not disturbed. The budgets of 2.1 hold | real Mac (the owner); parts in UI tests; 2.1 |
| PRD-02 | Open an article from the unread list | Scrolling the list keeps articles unread. Showing the body or the RSS summary saves the first read time | unit tests, synthetic app |
| PRD-04 | Write in the note | 3.1.3 and 3.3 hold. The note survives a restart, being offline, unsubscribing and the body's expiry, and works without AI. Japanese input is not disturbed | UI tests, real Mac (Japanese input, VoiceOver) |
| PRD-05 | Give the note to another AI | **Copy Markdown** (3.3) copies the text exactly; the app starts no app, makes no file, uses no network | unit tests, real Mac |
| PRD-08 | Set retention and deletion | Retention and deletion (3.3) hold. An expired body never looks readable | unit tests |
| PRD-09 | Read Stars again | 3.2 holds; the Star list can be read in order | unit tests, synthetic app |
| PRD-11 | Read many articles | Folders, counts without duplicates, icons and article images work (3.1.4, 3.4); a late, failed or offline image never changes the row height, the selection or the position | UI tests, real Mac |
| PRD-13 | A Mac without AI | With Writing Tools unavailable, the note can be written, edited and copied, and the app uses no network for AI (5) | real Mac (Writing Tools off) |
| PRD-14 | Add a subscription from a URL | Adding from a URL and the folder when adding (3.5) hold | unit tests, synthetic app, real Mac (Japanese input) |
| PRD-15 | Move from another reader with OPML | Importing OPML (3.5) holds | unit tests, real Mac (the menu, a real OPML file) |
| PRD-16 | Manage subscriptions | Managing subscriptions (3.5) holds, with the menu, Return on the selected row, the chooser and drag and drop | unit tests, real Mac (right-click, Return, drag) |
| PRD-17 | Narrow the list with a keyword | The list filter (3.1.4) holds | `ArticleFilterTests`, `ArticleFilterStoreTests`, `ReaderWorkspaceTests`, `ListFilterTests`; real Mac (a library of several thousand articles; a real input method) |
| PRD-18 | Read an article in another language | 3.6 holds; no text leaves the Mac | `ArticleTranslationTests`, `LanguageDecisionTests`, `TranslationTargetTests`, `TranslationTests`, `TranslationControllerTests`, `TranslationDetectionTests` (a fake translator); real Mac (a long English article into Japanese, a language pack download, a Mac without Apple Intelligence, VoiceOver) |
| PRD-19 | Send an article to the note | **Send Article to Note** (3.3) holds; nothing else in the note changes | unit tests (`NoteClipTests`); UI tests (`NoteInsertionTests`, `SendToNoteTests`); real Mac (Japanese input, undo, VoiceOver, a long note) |
| PRD-20 | Choose the app language | Language (3.7) holds for all seven display languages; article and note text stay unchanged | `AppLanguageTests`, `CatalogTests` (temporary preferences, native matching, compiled resources and fallback); real Mac (menus, Settings, errors, shortcuts, accessibility labels and text expansion in each language) |

### 7.1 Conditions to ship 1.0

These held for 1.0.0 (2026-10-25), and every later release keeps them ([decision 0071](decisions/0071-semantic-versions-and-a-milestone-per-release.md)).

- The store schema is versioned (`VersionedSchema`, architecture 3); a model change adds a schema version and a migration stage.
- CI runs a required check from the 1.0 release tag: a synthetic store with subscriptions, articles, read times, Stars and the note is opened by the new version and reopened, and nothing is lost. A skipped or not-run check is never a pass (architecture 5).
- The Bundle ID, the store location, signing and the sandbox do not change.
- The release is an ad hoc signed, not notarized DMG on GitHub Releases ([decision 0068](decisions/0068-an-ad-hoc-signed-dmg-on-github-releases.md)). A tag `vX.Y.Z` makes CI build it from that commit, with the version from the tag, its SHA-256 and a build provenance attestation, as a draft release. The owner checks that DMG on macOS 27 and publishes it; a published DMG is never replaced.
- The release notes say what changed, that the app is not notarized and how to open it, how to check the DMG, and that the library is kept.
