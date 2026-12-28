# Venera novel source configuration

Independent repository starter for the new novel module. This is a versioned
catalog descriptor, not a Venera comic-source JS index. The novel MVP accepts
these descriptors in Novel sources via explicit local JSON import
(see https://github.com/Road-White/venera/pull/4). Import remains offline.
A reviewed active OPDS 2 descriptor can offer a one-time metadata preview
only after explicit user confirmation of lawful access to that source.
Preview does not follow links, fetch images, automatically acquire books or
execute plugins. An eligible same-origin, explicit open-access OPDS 2
`text/plain` link can be imported into the local library with separate user
confirmation of lawful access (UTF-8 TXT only, <=5 MiB, no credentials, redirects,
paywalls or DRM bypass). No actual online source is enabled or tested here.
OPDS 1 remains unsupported; active status alone never authorizes network access.
Do not promote a source to active until its terms, rights and address have been
actually reviewed. The current entry remains disabled.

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
