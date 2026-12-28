# Venera novel source configuration

Independent repository starter for the new novel module. This is a versioned
catalog descriptor, not a Venera comic-source JS index. The novel MVP accepts these descriptors in Novel sources via explicit local
JSON import (see Venera PR #4). It displays catalog metadata offline; the OPDS
network client is not implemented, so active status is not network consent.

Project Gutenberg documents an OPDS 1 feed at the address recorded in index.json
and plans to discontinue XML OPDS in 2027. Its entry is disabled pending client
support, lawful access per territory and compliance with its terms, including
contact information and restrained requests. Do not send automated link probes
or scrape/download books; use approved catalog methods only. See
https://www.gutenberg.org/ebooks/offline_catalogs and
https://www.gutenberg.org/policy/terms_of_use.

Run python3 -m unittest discover -s tests and python3 validate.py --check.
Validation checks version, unique keys, HTTPS DNS links without credentials, query strings, fragments or nonstandard
ports; exact descriptor fields, 256 KiB/200-source limits and review
dates and rejects active sources with stale manual review. Weekly CI uses no
network requests to catalogs. Update lastReviewed only after actual manual
rights/address review. No book content or credentials belong here.
