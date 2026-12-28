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
No network access or remote plugin execution is introduced.

Limitations: logical pages are bounded text chunks, not typeset pagination or
chapter detection; no EPUB, external sources, remote catalog search, cloud sync,
or integrations with the comic history/collection database yet. Current search
finds text within one logical page and does not cross boundaries. Font size is
session-local. Future source JSON should use a novel-specific versioned schema
and explicit opt-in only, rather than executing comic-source scripts in a text
reader. Use only authorized sources and never embed credentials or content in
the config repository. This first slice is local and reversible.
