# 0074 A site with no feed may be followed through its page

- Status: valid (approved when its PR is merged)
- Date: 2026-12-26
- Decider: the owner, in the chat: update promise 2 now, with the wording the agent proposed, before deciding whether to build the feature.
- Changes: the vision's promise 2, last worded by [0056](0056-the-feed-text-only.md) point 3.

## Why

Some sites the owner wants to follow have no feed: nothing announced on the page and nothing at the usual paths (book.asahi.com and Anthropic News, checked on 2026-12-26). Promise 2 said the app "does not fetch pages on its own", so no form of following such a site fitted the vision. A quick check without rules for each site found the article list on both pages from the links alone, with some noise (category links, dates in titles). The app already reads a page the person gave it, to find a feed (0038) or an icon.

## Decision

1. Promise 2 now reads: "The source's text, as the source gives it. The app shows what the feed gives, and the original page is one key away. A site with no feed can be followed through the page the person subscribed to: the app reads only the titles and links on it, as often as it refreshes a feed. It never fetches an article's page on its own, and it does not get around paywalls or logins."
2. What stays forbidden when the app follows such a page: it does not open, on its own, the articles it finds there or any other page the links lead to; it does not take full text; it does not rewrite or guess the text; it does not get around paywalls or logins. An outside service that turns pages into feeds is still ruled out by promise 1. What the app already does is unchanged: the person opens an article's original page (`v`, `b`), adding a subscription reads the page given to find its feed (0038), and the app reads a site's home page once for its icon (specification 3.5).
3. The questions to ask when in doubt do not change. Rules for each site would add something to manage (question 2), so the candidate is a general one.

## Not included

The feature itself: no specification entry and no issue yet. It is one line in the roadmap's candidates; the owner decides later whether to build it.
