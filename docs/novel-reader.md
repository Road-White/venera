# Novel reader proof of concept

Venera can host a separate text reading module without breaking its comic reader.
The current ComicSource API returns comic metadata, chapter IDs and image URLs;
Reader uses gallery/image widgets, image cache, per-image page numbering and
comic-centric History/Favorites models. Reinterpreting images as text would
break their contracts. App's data directory, file picker, atomic write helper,
Flutter theme and navigation are reusable. Keep the novel type and library
independent, and later add a typed content/source abstraction for novel search,
chapters and text providers. A standalone app is not necessary for the first
slice; the module can be extracted after its model is stable.

This PR implements a local UTF-8 TXT reader: explicitly chosen file import
(5 MiB maximum), SHA-256 content identity/deduplication, local title search and
favorites, stable logical text pages, previous/next, text search, selectable
text, scalable font and progress persisted atomically in separate metadata.
A local source catalog page now imports schema-version-1 descriptor JSON and
shows source name, OPDS version, review date, catalog and terms URLs. It does
not activate or contact a catalog during import. A separate one-time, explicit
OPDS 2 metadata preview is available for reviewed active sources, with a separate
explicit import action for eligible open-access same-origin UTF-8 TXT links.
No remote plugin execution is introduced.

Limitations: logical pages are bounded text chunks, not typeset pagination or
chapter detection; no EPUB, arbitrary web scraping, cloud sync,
or integrations with the comic history/collection database yet. Current search
finds text within one logical page and does not cross boundaries. Font size is
session-local. The novel-specific versioned schema is compatible with the independent
source-config template. A user must explicitly choose a local JSON file and
confirm replacement; a reviewed descriptor does not grant network consent. Use only authorized sources and never embed credentials or content in
the config repository. This first slice is local and reversible.

## Importing offline descriptors

From Novel library, open Novel sources and select an `index.json` from the
novel configuration project. Schema 1 requires `schemaVersion` and `sources`;
all entries contain `key`, `name`, `version`, `catalogUrl`, `format` (`opds1`, `opds2` or `chapter-json`), `rightsUrl`, `status`, `checkMode` (`manual`), `lastReviewed`.
The 256 KiB / 200-entry limit, unique keys, strict review date and 90-day active
review limit reject malformed input. For schema 1, URLs are HTTPS DNS names
without credentials, query strings, fragments or nonstandard ports. Configs
are stored atomically in a separate `catalog/index.json` below the novel data
directory. Invalid re-imports leave the previous catalog unchanged. Disabled
sources remain disabled, and active entries alone do not permit networking.

## Home discovery and submitted searches

In **Source management**, choose **Enable source** for each reviewed
chapter-json or OPDS 2 source. Review its host and terms first. Import alone
does not enable it. **Revoke access** stops future grant-based requests without
removing books. A local, device-only grant is tied to the full descriptor.
Replacing it with changed metadata or removing and re-importing it requires
new approval. Expired reviews cannot be used.

Home fetches metadata for the selected enabled tab, with manual refresh and
cancel. Submitting a search (including selecting a history entry) queries all
enabled sources, up to four at a time. Supported OPDS 2 endpoints receive the
submitted keywords. Other catalogs are filtered locally. Typing sends nothing.
Cancel or revoke discards late results but cannot recall a request already sent.
Older discovery-only grants stay metadata-only. Choose **Enable reading** to
upgrade explicitly. New grants include chapter lists on opening details,
covers on request, chapter text on start/resume/selection/navigation, and
local import of an eligible OPDS TXT on reading or adding it. Discovery and
search never prefetch text. OPDS publications do not invent a chapter list.

For search matches with identical canonical work ID, title and author, use
the first reading-enabled edition in catalog order, preferring an edition
with saved reading progress. Ambiguous editions keep the selected result.
A source tab opens its own book. Shelf resume verifies the original source,
live edition, chapter ID and saved logical page. Missing chapters lead to
manual selection without overwriting the saved page. A changed edition or
unavailable page stops automatic resume. No progress is copied across sources.

### Book details and shelf status

Discovery and search open the same full page. It slides up unless reduced
motion is enabled. A saved chapter-json edition shows a disabled checkmark.
Adding an existing edition never rewrites progress or favorites.

For open OPDS TXT, a separate local index associates a hash of the source key,
catalog URL and exact text URL with the imported content ID. It holds at most
1,024 links and uses no title matching. A verified local copy is reused.
Old imports or a lost index cannot be inferred: check Bookshelf first.
If an import is interrupted or the link cannot be committed, an unresolved
reservation blocks automatic repeat downloads. First check Bookshelf. Only
if the book is unavailable, open the same OPDS publication in Details and
confirm **Retry once**. This may download the TXT again. Recovery checks the
exact reservation and current reading grant, cannot take over an active import,
and never clears other links. Successfully imported files remain
available from Bookshelf. The index is not a network authorization.

## OPDS 2 one-page metadata preview

Only a reviewed `active` source in `opds2` format offers the preview action.
The user must confirm lawful access to the specific catalog address each time.
The app makes one HTTPS GET for `application/opds+json`; it rejects redirects,
credentials, alternate ports, compression, proxy use and private/special-use
IPv4 addresses. It connects to the checked DNS address while retaining the
original HTTPS origin and normal certificate validation. IPv6-only sources
are not supported. The transfer has a 15-second limit and a 2 MiB byte cap.
The parser displays titles and authors from up to 200 publications, including
groups, following the [OPDS 2 specification](https://specs.opds.io/opds-2.0).
It ignores navigation, images, HTML and executable data. It retains a top-level
same-origin search link only when it is an OPDS 2 JSON link with `rel: search`,
`templated: true` and exactly the supported RFC 6570 `{?query}` suffix. The preview retains
only explicitly open-access `download` / `http://opds-spec.org/acquisition/open-access`
links of MIME `text/plain` with an HTTPS same-origin URL and no credentials,
query, fragment, templating, purchase/borrow/sample relation or properties.
No links are followed by the preview. If an eligible TXT is shown, the user must
separately confirm that the download is lawful under the source's terms.
One bounded request (same network safeguards, exact `text/plain`, 5 MiB/15 s)
then imports verified UTF-8 content through the existing atomic/deduplicating
local book store. No authentication, paywall/DRM handling, scraping, automatic
requests are implemented. The supplied Project Gutenberg OPDS 1
source remains disabled.

### Explicit OPDS 2 remote search

When an eligible search template is advertised, the preview shows a themed
search field and Search catalog action. The user enters a title or author and
confirms sending the query to the source host. The app URL-encodes exactly one
`query` parameter (1–128 characters) and requests one JSON metadata page using
the same address pinning, TLS, timeout and response limits as the preview.
No request occurs while typing, on cancel, or when returning to the original
catalog; failed searches preserve the previous results. A cross-origin,
credentialed, already-query-bearing, unsupported or ambiguous template is
not exposed. Configuration, TXT acquisition and chapter links remain
query-free. The search results are metadata only; downloading a permitted TXT
still requires a separate confirmation.

Tests use original synthetic data and injected fetchers, including a real local
book-store import and deduplication; no actual catalog or book server is contacted
in CI. Live catalog interoperability still requires an authorized active OPDS 2
source and explicit user confirmation.

## Online chapter source (schema 1, format chapter-json)

Novel sources now accepts a URL in addition to local descriptor JSON. The user
enters a public credential-free HTTPS URL and explicitly requests the bounded
configuration file (JSON MIME or text/plain for GitHub raw), sees the source
names/hosts, then confirms replacement. Invalid or cancelled imports preserve
previous configuration; importing does not fetch any book.
If system DNS supplies only synthetic benchmark-range addresses for
`raw.githubusercontent.com`, configuration import retries that fixed hostname
through Cloudflare DNS over HTTPS and still requires public IPv4 and normal
TLS validation. After explicit consent and active-source/same-origin validation,
chapter-json catalog, table of contents and individual chapter requests can use
the same narrowly scoped retry. Other hosts do not get this retry; mixed
benchmark/public or empty results and invalid fallback addresses remain
rejected. OPDS requests are unchanged.
The DNS retry includes only the hostname, not the path or book details.

Inspired by the source/search/chapter/content separation of [Legado](https://github.com/gedoor/legado),
this is a deliberately typed, non-executable provider with limited online access.
A reviewed active descriptor can set format to `chapter-json` and catalogUrl
to a JSON feed. Example metadata contracts (original samples):

```json
{"schemaVersion":1,"books":[{"id":"demo","title":"窗前的黎明","author":"示例作者","chaptersUrl":"toc.json"}]}
```

```json
{"schemaVersion":1,"chapters":[{"id":"c1","title":"第一章","textUrl":"chapter1.txt"},{"id":"c2","title":"第二章","textUrl":"chapter2.txt"}]}
```

Select Browse online novels, then Load online catalog, filter the current feed
by title/author, open the book's chapter list, and select a chapter. Without a reading grant this manual preview retains one-shot confirmation. Chapter is strict UTF-8 text,
rendered directly in the existing text reader with logical pagination, text
search and font controls; no whole-book download or local TXT import.
Only same-origin links with no credentials/query/fragment, public IPv4 DNS
pinning, TLS verification, no redirect/proxy/compression, 15s request timeout,
2 MiB metadata, up to 200 books and 2000 chapters and 1 MiB per chapter.
No automatic background access, scraping or executable source rules. Search
currently filters the loaded catalog rather than querying a remote search API;
online books appear in the same library once read or favorited; only metadata,
source identity, last chapter ID and logical page persist in a separate atomic
online shelf. A removed/changed/disabled source cannot be reopened. Each granted request and result is checked against the same local authorization revision.
Remote search for chapter-json (as distinct from OPDS 2) and broader source
compatibility are follow-up work.
Existing local TXT and OPDS flow are retained.

### Copy progress after updating US Classics

For `classics_us` 1.0.0 → 1.1.0, open PG #25332 or #11 from the new
catalog. Before reading or favoriting it, select **Copy progress from
Classics 1.0.0** on the chapter list and confirm the displayed page and
favorite status. Cancel leaves both records unchanged. The copy is local
and preserves the original. Use the source management browser to reach the chapter list before starting the book. Never replace a catalog without reviewing the
other sources that would be removed.

This option is limited to the two audited pinned catalogs and their matching
single-chapter editions. It requires saved chapter progress, an active current
source and no destination file. Other versions, changed chapter links and
existing records are not merged. The old record cannot authorize network
access. Restoring a still-valid original configuration restores its identity.

Unit/widget tests use original fixture text with no outside requests. The
Android emulator E2E additionally verified the original first-party public
HTTPS catalog, chapter selection, next chapter and reading after cold restart.
The chapter schema works with a legally authorized static HTTPS catalog server;
use only sources you are permitted to access. It is not a Legado rule importer.

### Shared visual shell

The local library, source manager, online catalog, chapter list and reader now
reuse Venera’s `Appbar` with shadow style; search inputs, book placeholders and
source actions use the app theme’s surface/secondary containers and tonal
buttons (no independent fixed palette). Local/online glyphs are placeholders,
not remote covers. Remaining work includes measuring the layouts on both mobile platforms,
including dark mode.
